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

for _, name in ipairs(DIALECTS) do
  T["test_" .. name .. "_conforms_to_the_evaluator_suite"] = function(self)
    local evaluator = sql.evaluator({ dialect = name, version = "99.0.0" })
    local report = conformance.run(self, evaluator, { plans_equal = plans_equal })
    self:assert_true(report.trees > 0)
  end
end

-- What each dialect refuses on a current server (version 99.0.0), as (kind, feature).
local REFUSED = {
  postgresql = {},
  mysql = { "join.full", "insert.returning", "update.returning", "delete.returning", "drop_index.if_exists",
    "alter_attribute.type", "alter_attribute.not_null" },
  mariadb = { "join.full", "update.returning", "alter_attribute.type", "alter_attribute.not_null" },
  sqlite = { "intersection.all", "difference.all", "insert.default" },
  sqlserver = { "intersection.all", "difference.all" },
}

for _, name in ipairs(DIALECTS) do
  T["test_" .. name .. "_supports_the_features_it_writes_and_refuses_the_others"] = function(self)
    local evaluator = sql.evaluator({ dialect = name, version = "99.0.0" })
    local refused = {}
    for _, key in ipairs(REFUSED[name]) do refused[key] = true end
    for kind, names in pairs(require("hecate.query").features) do
      -- SQLite and SQL Server refuse the alteration of an attribute as a whole kind
      local whole = kind == "alter_attribute" and (name == "sqlite" or name == "sqlserver")
      self:assert_equal(not whole, evaluator:supports(kind), kind)
      for _, feature in ipairs(names) do
        self:assert_equal(not whole and not refused[kind .. "." .. feature], evaluator:supports(kind, feature), kind .. "." .. feature)
      end
    end
    self:assert_false(evaluator:supports("join", "no_such_feature"))
    self:assert_false(evaluator:supports("no_such_kind", "all"))
  end
end

function T:test_an_old_or_unknown_server_refuses_what_it_may_lack()
  local unknown = sql.evaluator({ dialect = "sqlite" })
  self:assert_false(unknown:supports("join", "right"))
  self:assert_false(unknown:supports("join", "full"))
  self:assert_false(unknown:supports("insert", "returning"))
  self:assert_true(unknown:supports("join", "left"))
  self:assert_true(sql.evaluator({ dialect = "sqlite", version = "3.39.0" }):supports("join", "full"))
  self:assert_false(sql.evaluator({ dialect = "mariadb" }):supports("delete", "returning"))
  self:assert_true(sql.evaluator({ dialect = "mariadb", version = "10.5.8-MariaDB" }):supports("delete", "returning"))
  self:assert_false(sql.evaluator({ dialect = "mariadb", version = "10.5.8-MariaDB" }):supports("update", "returning"))
end

function T:test_a_refused_feature_is_an_unsupported_node_error_and_a_translation_error_for_a_direct_call()
  local query = require("hecate.query")
  local users = query.relation("users", { attribute_names = { "id" } })
  local orders = query.relation("orders", { attribute_names = { "user_id" } })
  local tree = query.from(users):full_join(query.from(orders), users.id:equals(orders.user_id))
  local evaluator = sql.evaluator({ dialect = "mysql", version = "99.0.0" })
  local err = self:assert_error(function() evaluator:compile(tree) end)
  self:assert_true(require("hecate.core").is_instance_of(err, query.UnsupportedNodeError))
  self:assert_equal("join", err.context.kind)
  self:assert_equal("full", err.context.feature)
  local direct = self:assert_error(function() sql.dialect.translator_for({ dialect = "mysql" }):translate(tree) end)
  self:assert_true(require("hecate.core").is_instance_of(direct, sql.TranslationError))
  self:assert_equal("unsupported_feature", direct.context.reason)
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
