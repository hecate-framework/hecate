---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch  -- the tests pass invalid arguments on purpose
-- Expressions: literals are always bound as parameters, NULL is explicit, predicates and arithmetic build immutable nodes.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("ExpressionTest")

local users = query.relation("users", { attribute_names = { "id", "age", "email" } })

--- Asserts that `fn` raises an instance of `class` with `context.reason`; returns the error.
local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

function T:test_a_literal_operand_becomes_a_bound_parameter_never_text()
  local node = users.id:equals(42)
  self:assert_equal("comparison", node.kind)
  self:assert_equal("equals", node.operator)
  self:assert_equal("attribute", node.left.kind)
  self:assert_equal("parameter", node.right.kind)
  self:assert_equal(42, node.right.value)
end

function T:test_a_string_that_looks_like_sql_stays_a_parameter_value()
  local node = users.email:equals("x' OR '1'='1")
  self:assert_equal("parameter", node.right.kind)
  self:assert_equal("x' OR '1'='1", node.right.value)
end

function T:test_a_boolean_a_number_and_a_string_are_accepted_as_literals()
  self:assert_equal(true, users.id:equals(true).right.value)
  self:assert_equal(1.5, users.id:equals(1.5).right.value)
  self:assert_equal("a", users.id:equals("a").right.value)
end

function T:test_nil_is_refused_and_the_message_points_to_null()
  local err = raises(self, query.InvalidExpressionError, "missing_operand", function() users.id:equals(nil) end)
  self:assert_true(tostring(err):find("is_null", 1, true) ~= nil)
  self:assert_true(tostring(err):find("query.Expression.equals", 1, true) ~= nil)
end

function T:test_a_table_a_function_and_a_non_finite_number_are_refused()
  raises(self, query.InvalidExpressionError, "invalid_operand", function() users.id:equals({}) end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() users.id:equals(print) end)
  raises(self, query.InvalidExpressionError, "non_finite_number", function() users.id:equals(0 / 0) end)
  raises(self, query.InvalidExpressionError, "non_finite_number", function() users.id:equals(math.huge) end)
end

function T:test_null_is_never_compared_with_an_operator()
  raises(self, query.InvalidExpressionError, "null_operand", function() users.id:equals(query.null) end)
  raises(self, query.InvalidExpressionError, "null_operand", function() users.id:between(query.null, 3) end)
  raises(self, query.InvalidExpressionError, "null_operand", function() users.id:in_list({ 1, query.null }) end)
end

function T:test_null_is_an_expression_that_can_be_projected()
  self:assert_equal("null", query.null.kind)
  self:assert_true(core.is_instance_of(query.null, query.Expression))
  self:assert_equal("projection", query.from(users):projection(query.null:rename("nothing")).kind)
end

function T:test_the_six_comparison_operators()
  local expected = {
    equals = "equals", not_equals = "not_equals", less_than = "less_than", less_than_or_equal = "less_than_or_equal",
    greater_than = "greater_than", greater_than_or_equal = "greater_than_or_equal",
  }
  for method, operator in pairs(expected) do
    local node = users.age[method](users.age, 18)
    self:assert_equal("comparison", node.kind)
    self:assert_equal(operator, node.operator)
  end
end

function T:test_two_attributes_compare_without_a_parameter()
  local other = query.relation("orders", { attribute_names = { "user_id" } })
  local node = users.id:equals(other.user_id)
  self:assert_equal("attribute", node.right.kind)
  self:assert_equal("orders", node.right.qualifier)
  self:assert_equal("user_id", node.right.name)
end

function T:test_is_null_and_is_not_null()
  local node = users.email:is_null()
  self:assert_equal("is_null", node.kind)
  self:assert_equal(false, node.negated)
  self:assert_equal(true, users.email:is_not_null().negated)
end

function T:test_between_binds_both_bounds()
  local node = users.age:between(18, 65)
  self:assert_equal("between", node.kind)
  self:assert_equal(18, node.low.value)
  self:assert_equal(65, node.high.value)
end

function T:test_in_list_binds_every_item_and_refuses_an_empty_list()
  local node = users.id:in_list({ 1, 2, 3 })
  self:assert_equal("in_list", node.kind)
  self:assert_equal(3, #node.items)
  self:assert_equal(2, node.items[2].value)
  raises(self, query.InvalidExpressionError, "empty_list", function() users.id:in_list({}) end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() users.id:in_list(5) end)
end

function T:test_in_list_copies_the_given_array()
  local array = { 1, 2 }
  local node = users.id:in_list(array)
  array[1] = 99
  array[3] = 3
  self:assert_equal(1, node.items[1].value)
  self:assert_equal(2, #node.items)
end

function T:test_like_binds_the_pattern_and_keeps_the_escape_character()
  local node = users.email:like("%@example.com", "\\")
  self:assert_equal("like", node.kind)
  self:assert_equal("%@example.com", node.pattern.value)
  self:assert_equal("\\", node.escape)
  self:assert_equal(nil, users.email:like("a%").escape)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() users.email:like("a", "ab") end)
end

function T:test_conjunction_disjunction_and_negation()
  local a, b = users.age:greater_than(18), users.age:less_than(65)
  local both = a:conjunction(b)
  self:assert_equal("conjunction", both.kind)
  self:assert_equal(2, #both.operands)
  local either = query.disjunction(a, b, users.id:equals(1))
  self:assert_equal("disjunction", either.kind)
  self:assert_equal(3, #either.operands)
  local negated = a:negation()
  self:assert_equal("negation", negated.kind)
  self:assert_equal(a, negated.operand)
  -- negation is a method only
  self:assert_equal(nil, query.negation)
end

function T:test_the_free_conjunction_and_disjunction_take_a_list_of_predicates()
  local a, b, c = users.age:greater_than(18), users.age:less_than(65), users.id:equals(1)
  local both = query.conjunction({ a, b, c })
  self:assert_equal("conjunction", both.kind)
  self:assert_equal(3, #both.operands)
  self:assert_equal(a, both.operands[1])
  self:assert_equal(c, both.operands[3])
  self:assert_equal(tostring(query.conjunction(a, b, c)), tostring(both))
  self:assert_equal(2, #query.disjunction({ a, false }).operands)
  self:assert_equal(1, #query.disjunction({ a }).operands)
  self:assert_equal(1, #query.conjunction(a).operands)
  raises(self, query.InvalidExpressionError, "empty_list", function() query.conjunction({}) end)
  raises(self, query.InvalidExpressionError, "missing_operand", function() query.disjunction({ a, nil, b }) end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.conjunction({ a, users.id:plus(1) }) end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() query.conjunction(query.relation("t")) end)
  -- the method takes the operands that follow the receiver
  self:assert_equal(3, #a:conjunction(b, c).operands)
end

function T:test_a_boolean_connective_needs_an_operand_and_refuses_a_non_predicate()
  raises(self, query.InvalidExpressionError, "empty_list", function() query.conjunction() end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.conjunction(users.id:plus(1)) end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.null:negation() end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.disjunction("text") end)
end

function T:test_arithmetic_operators()
  local expected = { plus = "plus", minus = "minus", times = "times", divided_by = "divided_by", modulo = "modulo" }
  for method, operator in pairs(expected) do
    local node = users.age[method](users.age, 2)
    self:assert_equal("arithmetic", node.kind)
    self:assert_equal(operator, node.operator)
    self:assert_equal(2, node.right.value)
  end
end

function T:test_arithmetic_composes_with_comparison()
  local node = users.age:plus(1):greater_than(18)
  self:assert_equal("comparison", node.kind)
  self:assert_equal("arithmetic", node.left.kind)
end

function T:test_raw_binds_its_parameters_in_order()
  local node = query.raw("lower(?) = ?", { "A", 3 })
  self:assert_equal("raw", node.kind)
  self:assert_equal("lower(?) = ?", node.text)
  self:assert_equal(2, #node.parameters)
  self:assert_equal("A", node.parameters[1].value)
  self:assert_equal("parameter", node.parameters[2].kind)
end

function T:test_raw_without_placeholders_has_no_parameters_and_a_doubled_question_mark_is_a_literal_one()
  self:assert_equal(0, #query.raw("now()").parameters)
  self:assert_equal(1, #query.raw("data ?? 'k' AND id = ?", { 1 }).parameters)
end

function T:test_raw_refuses_a_placeholder_count_that_differs_from_its_parameters()
  raises(self, query.InvalidExpressionError, "placeholder_mismatch", function() query.raw("a = ?", {}) end)
  raises(self, query.InvalidExpressionError, "placeholder_mismatch", function() query.raw("a = 1", { 1 }) end)
  raises(self, query.InvalidExpressionError, "invalid_text", function() query.raw("") end)
  raises(self, query.InvalidExpressionError, "invalid_text", function() query.raw(5) end)
  raises(self, query.InvalidExpressionError, "placeholder_mismatch", function() query.raw("a = ?", { nil }) end)
end

function T:test_raw_parameters_are_values_never_expressions()
  raises(self, query.InvalidExpressionError, "invalid_operand", function() query.raw("a = ?", { users.id }) end)
end

function T:test_raw_can_be_used_as_a_predicate_and_as_an_operand()
  self:assert_equal("selection", query.from(users):selection(query.raw("age > ?", { 3 })).kind)
  self:assert_equal("comparison", query.raw("count(*)"):greater_than(2).kind)
end

function T:test_a_parameter_can_be_built_explicitly()
  local node = query.parameter("x")
  self:assert_equal("parameter", node.kind)
  self:assert_equal("x", node.value)
  raises(self, query.InvalidExpressionError, "missing_operand", function() query.parameter(nil) end)
end

function T:test_rename_of_an_expression_names_an_output_attribute()
  local node = users.age:plus(1):rename("next_age")
  self:assert_equal("rename", node.kind)
  self:assert_equal("next_age", node.name)
  self:assert_equal("arithmetic", node.operand.kind)
  raises(self, query.InvalidNameError, "invalid_name", function() users.age:rename("") end)
end

function T:test_order_keys()
  local ascending = users.age:ascending()
  self:assert_equal("order_key", ascending.kind)
  self:assert_equal("ascending", ascending.direction)
  self:assert_equal(nil, ascending.nulls)
  local descending = users.age:descending("last")
  self:assert_equal("descending", descending.direction)
  self:assert_equal("last", descending.nulls)
  self:assert_equal("first", users.age:ascending("first").nulls)
  raises(self, query.InvalidExpressionError, "invalid_nulls_order", function() users.age:ascending("middle") end)
end

function T:test_a_builder_never_mutates_its_receiver()
  local before = tostring(users.age)
  users.age:equals(1)
  users.age:plus(1)
  users.age:rename("a")
  users.age:descending()
  self:assert_equal(before, tostring(users.age))
  local err = self:assert_error(function() users.age.operator = "x" end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError))
  local node = users.id:in_list({ 1 })
  self:assert_true(core.is_instance_of(self:assert_error(function() node.items[1] = 5 end), core.ConformanceError))
end

function T:test_the_same_construction_gives_the_same_structure()
  local function build() return users.age:between(1, 5):conjunction(users.email:like("a%")):negation() end
  local first, second = build(), build()
  self:assert_equal(tostring(first), tostring(second))
  self:assert_true(first == second)
  self:assert_false(first == users.age:between(1, 6):conjunction(users.email:like("a%")):negation())
end

return core.finalise(T)
