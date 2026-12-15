---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch  -- the tests pass invalid arguments on purpose
-- The node contract that the translators of `sql` rely on: `kind`, documented fields, `children` in walk order, `accept`.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("NodeTest")

local users = query.relation("users", { "id", "age" })

local ALL_KINDS = {
  "relation", "selection", "projection", "ordering", "limit", "offset", "distinct", "attribute", "parameter", "null",
  "comparison", "is_null", "between", "in_list", "like", "conjunction", "disjunction", "negation", "arithmetic", "raw",
  "order_key", "rename", "join", "union", "intersection", "difference", "aggregate", "grouping", "having",
  "renamed_query", "scalar_query", "exists", "in_query", "common_table", "with",
}

--- A visitor that records the kinds of the nodes it reaches, depth first, in walk order.
local function recording_visitor(kinds)
  local visitor = {}
  for _, kind in ipairs(ALL_KINDS) do
    visitor[kind] = function(self, node)
      kinds[#kinds + 1] = kind
      for _, child in ipairs(node:children()) do child:accept(self) end
    end
  end
  return visitor
end

function T:test_every_node_is_an_instance_of_node_with_a_kind()
  for _, node in ipairs({ users, users.id, query.null, query.parameter(1), users:limit(1), users.id:ascending() }) do
    self:assert_true(core.is_instance_of(node, query.Node))
    self:assert_equal("string", type(node.kind))
  end
end

function T:test_children_follow_the_order_of_the_fields()
  local node = users.age:between(1, 5)
  local children = node:children()
  self:assert_equal(3, #children)
  self:assert_equal("attribute", children[1].kind)
  self:assert_equal(1, children[2].value)
  self:assert_equal(5, children[3].value)
  self:assert_equal(0, #users:children())
  self:assert_equal(0, #users.id:children())
end

function T:test_the_walk_visits_parameters_depth_first_and_left_to_right()
  local q = users:selection(users.age:between(1, 5):conjunction(users.id:in_list({ 7, 8 }))):limit(3)
  local values = {}
  local visitor = {}
  function visitor:limit(node) node.input:accept(self) end
  function visitor:selection(node) node.predicate:accept(self) end
  function visitor:conjunction(node) for _, operand in ipairs(node.operands) do operand:accept(self) end end
  function visitor:between(node) for _, child in ipairs(node:children()) do child:accept(self) end end
  function visitor:in_list(node) for _, child in ipairs(node:children()) do child:accept(self) end end
  function visitor:attribute() end
  function visitor:parameter(node) values[#values + 1] = node.value end
  q:accept(visitor)
  self:assert_equal("1,5,7,8", table.concat(values, ","))
end

function T:test_accept_dispatches_on_the_kind_and_returns_the_handler_result()
  local visitor = { attribute = function(_, node) return node.qualifier .. "." .. node.name end }
  self:assert_equal("users.id", users.id:accept(visitor))
end

function T:test_accept_raises_when_the_visitor_has_no_handler_for_the_kind()
  local err = self:assert_error(function() users.id:accept({}) end)
  self:assert_true(core.is_instance_of(err, query.UnsupportedNodeError))
  self:assert_equal("attribute", err.context.kind)
  self:assert_equal("hecate.query.UnsupportedNodeError", err.code)
end

function T:test_a_generic_walk_reaches_every_kind_of_a_whole_tree()
  local kinds = {}
  local q = users:selection(users.id:equals(1)):projection(users.id):ordering(users.id:descending())
  q:accept(recording_visitor(kinds))
  self:assert_equal(
    "ordering,projection,selection,relation,comparison,attribute,parameter,attribute,order_key,attribute",
    table.concat(kinds, ","))
end

function T:test_the_error_codes_are_the_full_class_names()
  self:assert_equal("hecate.query.InvalidExpressionError", query.InvalidExpressionError.code)
  self:assert_equal("hecate.query.InvalidNameError", query.InvalidNameError.code)
  self:assert_true(core.is_instance_of(query.InvalidExpressionError({ message = "m" }), core.ArgumentError))
end

return core.finalise(T)
