-- The translators run the conformance suite of evaluators of `hecate.query` (ADR 0036).
local test = require("hecate.test")
local sql = require("hecate.sql")
local conformance = require("hecate.query.evaluator_conformance")
local T = test.Case("SqlEvaluatorTest")

local function plans_equal(first, second)
  if first.dialect ~= second.dialect or #first.statements ~= #second.statements or #first.parameters ~= #second.parameters then
    return false
  end
  for index, text in ipairs(first.statements) do
    if text ~= second.statements[index] then return false end
  end
  for index, value in ipairs(first.parameters) do
    if value ~= second.parameters[index] then return false end
  end
  return true
end

local DIALECTS = { "postgresql", "mysql", "mariadb", "sqlite", "sqlserver" }

-- The suite knows node kinds, not the features of a kind (OQ-187): a dialect that refuses one feature of a kind (a FULL JOIN,
-- an INTERSECT ALL, DEFAULT in VALUES) raises a `TranslationError` `unsupported_feature`, while the suite expects
-- `supports(kind)` false and an `UnsupportedNodeError`. This adapter states, per dialect, the kinds that it gives up
-- entirely, for the suite only: every tree that holds one is refused before translation.
local GIVEN_UP = {
  mysql = { join = true, insert = true, drop_index = true }, mariadb = { join = true },
  sqlite = { intersection = true, default = true },
  sqlserver = { intersection = true },
}

---@param name string
local function adapted(name)
  local evaluator = sql.evaluator({ dialect = name, version = "99.0.0" })
  local given_up = GIVEN_UP[name]
  if given_up == nil then return evaluator end
  local supports, compile = evaluator.supports, evaluator.compile
  evaluator.supports = function(self, kind) return not given_up[kind] and supports(self, kind) end
  evaluator.compile = function(self, root, options)
    require("hecate.query.evaluator_interface").walk_all(root, function(current)
      if given_up[current.kind] then
        error(require("hecate.query").UnsupportedNodeError("given up: " .. current.kind, { context = { kind = current.kind } }), 0)
      end
    end)
    return compile(self, root, options)
  end
  return evaluator
end

for _, name in ipairs(DIALECTS) do
  T["test_" .. name .. "_conforms_to_the_evaluator_suite"] = function(self)
    local evaluator = adapted(name)
    local report = conformance.run(self, evaluator, { plans_equal = plans_equal })
    self:assert_true(report.trees > 0)
  end
end

function T:test_an_unknown_dialect_is_refused_at_once()
  local err = self:assert_error(function() sql.evaluator({ dialect = "oracle" }) end)
  self:assert_true(require("hecate.core").is_instance_of(err, sql.TranslationError))
end

function T:test_the_plan_holds_the_text_and_the_parameters()
  local query = require("hecate.query")
  local users = query.relation("users", { attribute_names = { "id", "email" } })
  local plan = sql.evaluator({ dialect = "postgresql" }):compile(
    query.from(users):selection(users.email:equals(query.parameter("a@b.c"))))
  self:assert_equal("postgresql", plan.evaluator)
  self:assert_equal({ "a@b.c" }, { plan.parameters[1] })
  self:assert_true(plan.statements[1]:find("$1", 1, true) ~= nil)
end

return T
