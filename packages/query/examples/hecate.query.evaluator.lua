-- An evaluator turns a tree into a plan. This one only collects the bound
-- values; a translator of `hecate.sql` also writes the text. `prepare` checks
-- the root, `walk_all` visits the parameters, sub-queries included.
local core = require("hecate.core")
local query = require("hecate.query")
local interface = require("hecate.query.evaluator_interface")

local Collector = core.class("Collector", nil, { implements = { query.Evaluator } })
function Collector:name() return "collector" end
function Collector:capabilities()
  return { collation = "binary", like_case_sensitive = true, integer_overflow = "error" }
end
local KINDS = {
  relation = true, selection = true, projection = true, attribute = true, parameter = true, comparison = true,
  conjunction = true, in_query = true, delete = true,
}
function Collector:supports(kind, feature) return feature == nil and KINDS[kind] == true end
function Collector:compile(root)
  interface.prepare(root)
  local values = {}
  interface.walk_all(root, function(current)
    if not KINDS[current.kind] then
      error(query.UnsupportedNodeError("collector: unsupported kind " .. current.kind, { context = { kind = current.kind } }))
    end
    if current.kind == "parameter" then
      ---@cast current hecate.query.Parameter
      values[#values + 1] = current.value
    end
  end)
  return query.Plan({ parameters = values, evaluator = self:name() })
end
core.finalise(Collector)

local users = query.relation("users", { attribute_names = { "id", "email" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id" } })
local inner = query.from(orders):selection(orders.id:equals(7)):projection(orders.user_id)
local tree = query.from(users):selection(users.email:equals("a@example.org"):conjunction(users.id:in_query(inner)))

local plan = Collector():compile(tree)
print(plan.evaluator, #plan.parameters, plan.parameters[1], plan.parameters[2])
-- Prints: collector	2	a@example.org	7

-- The same tree gives an equal plan.
print(plan == Collector():compile(tree))
-- Prints: true

-- An incomplete statement is refused before anything else.
local _, err = pcall(function() return Collector():compile(query.delete(users)) end)
print(err.context.reason)
-- Prints: incomplete_statement

-- The conformance suite runs an evaluator against the whole contract, from the
-- tests of its package: `conformance.run(case, Collector(), options)`.
