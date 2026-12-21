---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch  -- the tests pass invalid arguments on purpose
-- Joins, set operators, aggregates, grouping, having, sub-queries, rename of a query and common table expressions.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("CompositionTest")

local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

local EXPRESSION, NAME = query.InvalidExpressionError, query.InvalidNameError

local users = query.relation("users", { attribute_names = { "id", "email" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })
local from = query.from

-- Join -------------------------------------------------------------------------------------------------------------

function T:test_a_join_holds_its_type_inputs_and_predicate_and_the_attributes_stay_qualified()
  local on = orders.user_id:equals(users.id)
  local joined = query.from(users):join(orders, on)
  self:assert_equal("join", joined.kind)
  self:assert_equal("inner", joined.join_type)
  self:assert_equal(from(users), joined.left)
  self:assert_equal(from(orders), joined.right)
  self:assert_equal(on, joined.on)
  self:assert_equal("users", users.id.qualifier)
  self:assert_equal("orders", orders.id.qualifier)
  self:assert_true(users.id ~= orders.id)
  local selected = joined:selection(orders.total:greater_than(10)):projection(users.email, orders.id)
  self:assert_equal("orders", selected.items[2].qualifier)
end

function T:test_every_join_type_has_its_builder()
  local on = orders.user_id:equals(users.id)
  self:assert_equal("left", query.from(users):left_join(orders, on).join_type)
  self:assert_equal("right", query.from(users):right_join(orders, on).join_type)
  self:assert_equal("full", query.from(users):full_join(orders, on).join_type)
  local cross = query.from(users):cross_join(orders)
  self:assert_equal("cross", cross.join_type)
  self:assert_equal(nil, cross.on)
end

function T:test_the_condition_of_a_join_is_a_predicate_and_a_boolean_is_accepted()
  raises(self, EXPRESSION, "not_a_predicate", function() query.from(users):join(orders, users.id:plus(1)) end)
  raises(self, EXPRESSION, "missing_operand", function() query.from(users):join(orders, nil) end)
  self:assert_equal("parameter", query.from(users):join(orders, true).on.kind)
end

function T:test_the_other_input_of_a_join_must_be_a_query()
  raises(self, EXPRESSION, "not_a_query", function() query.from(users):join(users.id, true) end)
  raises(self, EXPRESSION, "not_a_query", function() query.from(users):cross_join(nil) end)
end

function T:test_a_self_join_with_the_same_qualifier_is_ambiguous_and_an_alias_solves_it()
  raises(self, NAME, "ambiguous_qualifier", function() from(users):join(users, users.id:equals(users.id)) end)
  local managers = query.relation("users", { attribute_names = { "id", "email" }, alias = "managers" })
  local joined = from(users):join(managers, managers.id:equals(users.id))
  self:assert_equal("managers", joined.right.alias)
  self:assert_equal("users", joined.right.name)
  local users_as_orders = query.relation("users", { alias = "orders" })
  raises(self, NAME, "ambiguous_qualifier", function() from(users):join(orders, true):join(users_as_orders, true) end)
end

function T:test_a_condition_reading_a_qualifier_that_the_join_does_not_provide_is_refused()
  local payments = query.relation("payments", { attribute_names = { "id" } })
  raises(self, EXPRESSION, "unknown_qualifier", function() query.from(users):join(orders, payments.id:equals(users.id)) end)
  -- an attribute of a sub-query is the sub-query's own
  local inner = query.from(payments):selection(payments.id:equals(1)):exists()
  self:assert_equal("join", query.from(users):join(orders, inner).kind)
end

function T:test_a_join_input_that_has_no_name_must_become_a_derived_table_first()
  local active = from(orders):selection(orders.total:greater_than(0))
  raises(self, EXPRESSION, "unnamed_input", function() from(users):join(active, true) end)
  raises(self, EXPRESSION, "unnamed_input", function() active:join(users, true) end)
  local derived = query.relation(active, { alias = "active_orders" })
  local joined = from(users):join(derived, derived.id:equals(users.id))
  self:assert_equal("renamed_query", joined.right.kind)
  -- a join is a named input: three relations
  local payments = query.relation("payments", { attribute_names = { "order_id" } })
  local three = joined:join(payments, payments.order_id:equals(derived.id))
  self:assert_equal("join", three.left.kind)
end

function T:test_an_aggregate_is_refused_in_a_join_condition_and_in_a_selection()
  raises(self, EXPRESSION, "aggregate_misplaced", function() query.from(users):join(orders, query.count():greater_than(1)) end)
  raises(self, EXPRESSION, "aggregate_misplaced", function() query.from(orders):selection(query.sum(orders.total):greater_than(1)) end)
end

function T:test_the_children_of_a_join_are_in_walk_order()
  local on = orders.user_id:equals(users.id)
  local children = query.from(users):join(orders, on):children()
  self:assert_equal(3, #children)
  self:assert_equal(from(users), children[1])
  self:assert_equal(from(orders), children[2])
  self:assert_equal(on, children[3])
end

-- Set operators ----------------------------------------------------------------------------------------------------

function T:test_set_operators_hold_their_inputs_and_the_all_variant()
  local a, b = query.from(users):projection(users.id), query.from(orders):projection(orders.user_id)
  for _, case in ipairs({
    { "union", a:union(b), a:union_all(b) },
    { "intersection", a:intersection(b), a:intersection_all(b) },
    { "difference", a:difference(b), a:difference_all(b) },
  }) do
    self:assert_equal(case[1], case[2].kind)
    self:assert_equal(false, case[2].all)
    self:assert_equal(true, case[3].all)
    self:assert_equal(a, case[2].left)
    self:assert_equal(b, case[2].right)
  end
end

function T:test_set_operators_need_the_same_arity_when_it_is_known()
  local one = query.from(users):projection(users.id)
  local two = query.from(users):projection(users.id, users.email)
  local err = raises(self, EXPRESSION, "arity_mismatch", function() one:union(two) end)
  self:assert_equal(1, err.context.left)
  self:assert_equal(2, err.context.right)
  raises(self, EXPRESSION, "arity_mismatch", function() one:intersection_all(two) end)
  raises(self, EXPRESSION, "arity_mismatch", function() two:difference(one) end)
  raises(self, EXPRESSION, "not_a_query", function() one:union(users.id) end)
  -- an unknown arity (no declared attribute) is left to the database
  self:assert_equal("union", one:union(query.relation("legacy")).kind)
  -- relations with declared attributes: their arity is known
  raises(self, EXPRESSION, "arity_mismatch", function() query.from(users):union(orders) end)
end

function T:test_the_arity_follows_the_operators()
  self:assert_equal(2, from(users):arity())
  self:assert_equal(nil, from(query.relation("t")):arity())
  self:assert_equal(2, query.from(users):selection(users.id:equals(1)):limit(1):arity())
  self:assert_equal(5, query.from(users):cross_join(orders):arity())
  self:assert_equal(1, from(query.relation(from(users):projection(users.id), { alias = "u" })):arity())
end

-- Aggregates -------------------------------------------------------------------------------------------------------

function T:test_aggregates_are_expressions_with_an_operator()
  local count = query.count()
  self:assert_equal("aggregate", count.kind)
  self:assert_equal("count", count.operator)
  self:assert_equal(nil, count.operand)
  self:assert_true(core.is_instance_of(count, query.Expression))
  for operator, builder in pairs({
    count = query.count, count_distinct = query.count_distinct, sum = query.sum, average = query.average,
    minimum = query.minimum, maximum = query.maximum,
  }) do
    local aggregate = builder(orders.total)
    self:assert_equal(operator, aggregate.operator)
    self:assert_equal(orders.total, aggregate.operand)
  end
  self:assert_equal("rename", query.count():rename("n").kind)
  self:assert_equal("comparison", query.sum(orders.total):greater_than(100).kind)
end

function T:test_an_aggregate_other_than_count_needs_an_operand_that_is_not_an_aggregate()
  raises(self, EXPRESSION, "missing_operand", function() query.sum(nil) end)
  raises(self, EXPRESSION, "missing_operand", function() query.count_distinct(nil) end)
  raises(self, EXPRESSION, "nested_aggregate", function() query.sum(query.count()) end)
  raises(self, EXPRESSION, "nested_aggregate", function() query.maximum(query.sum(orders.total):plus(1)) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.average({}) end)
  -- the aggregate of a sub-query's own aggregate is not nested
  local inner = query.from(orders):projection(query.count()):scalar()
  self:assert_equal("aggregate", query.sum(inner:plus(1)).kind)
end

-- Grouping and having ----------------------------------------------------------------------------------------------

function T:test_grouping_and_having_build_on_each_other()
  local grouped = query.from(orders):grouping(orders.user_id)
  self:assert_equal("grouping", grouped.kind)
  self:assert_equal(1, #grouped.keys)
  local kept = grouped:having(query.sum(orders.total):greater_than(100))
  self:assert_equal("having", kept.kind)
  self:assert_equal(grouped, kept.input)
  local q = kept:projection(orders.user_id, query.sum(orders.total):rename("revenue"))
  self:assert_equal("projection", q.kind)
  self:assert_equal("having", kept:having(true).kind)
end

function T:test_grouping_needs_a_key_without_aggregate_and_having_needs_a_grouping()
  raises(self, EXPRESSION, "empty_list", function() query.from(orders):grouping() end)
  raises(self, EXPRESSION, "aggregate_misplaced", function() query.from(orders):grouping(query.count()) end)
  raises(self, EXPRESSION, "not_grouped", function() query.from(orders):having(true) end)
  raises(self, EXPRESSION, "not_a_predicate", function() query.from(orders):grouping(orders.user_id):having(orders.total:plus(1)) end)
end

-- Sub-queries ------------------------------------------------------------------------------------------------------

function T:test_a_query_is_a_scalar_expression_through_scalar()
  local average = query.from(orders):projection(query.average(orders.total)):scalar()
  self:assert_equal("scalar_query", average.kind)
  self:assert_true(core.is_instance_of(average, query.Expression))
  local q = query.from(orders):selection(orders.total:greater_than(average))
  self:assert_equal("comparison", q.predicate.kind)
  self:assert_equal(average, q.predicate.right)
  self:assert_equal("scalar_query", from(orders):projection(orders.id):scalar().kind)
  raises(self, EXPRESSION, "arity_mismatch", function() from(orders):projection(orders.id, orders.total):scalar() end)
  -- the free functions are gone: scalar, exists and negation are methods only
  self:assert_equal(nil, query.scalar)
  self:assert_equal(nil, query.exists)
  self:assert_equal(nil, query.negation)
end

function T:test_exists_is_a_predicate_and_negation_gives_not_exists()
  local has_orders = query.from(orders):selection(orders.user_id:equals(users.id)):exists()
  self:assert_equal("exists", has_orders.kind)
  self:assert_equal("exists", from(orders):exists().kind)
  local q = query.from(users):selection(has_orders)
  self:assert_equal(has_orders, q.predicate)
  self:assert_equal("negation", query.from(users):selection(has_orders:negation()).predicate.kind)
end

function T:test_in_query_tests_membership_in_a_query_of_one_attribute()
  local ids = query.from(orders):projection(orders.user_id)
  local predicate = users.id:in_query(ids)
  self:assert_equal("in_query", predicate.kind)
  self:assert_equal(users.id, predicate.operand)
  self:assert_equal(ids, predicate.query)
  self:assert_equal(predicate, query.from(users):selection(predicate).predicate)
  -- a relation namespace is the whole relation: its known arity (3) is not 1
  raises(self, EXPRESSION, "arity_mismatch", function() users.id:in_query(orders) end)
  self:assert_equal("in_query", users.id:in_query(query.relation("ids")).kind)
  self:assert_equal("orders", users.id:in_query(query.relation("orders")).query.name)
  raises(self, EXPRESSION, "not_a_query", function() users.id:in_query(orders.id) end)
  raises(self, EXPRESSION, "not_a_query", function() users.id:in_query({}) end)
end

function T:test_a_literal_in_a_sub_query_is_still_a_parameter_reached_in_walk_order()
  local q = query.from(users):selection(users.id:in_query(query.from(orders):selection(orders.total:greater_than(5)):projection(orders.user_id))
    :conjunction(users.email:equals("a@b")))
  local values = {}
  local visitor = setmetatable({}, { __index = function(_, kind)
    return function(self, n)
      if kind == "parameter" then values[#values + 1] = n.value end
      for _, child in ipairs(n:children()) do child:accept(self) end
    end
  end })
  q:accept(visitor)
  self:assert_equal(2, #values)
  self:assert_equal(5, values[1])
  self:assert_equal("a@b", values[2])
end

function T:test_a_derived_table_in_a_sub_query_and_in_a_set_operator_takes_the_namespace_or_the_query()
  local ids = query.relation(from(orders):projection(orders.user_id), { alias = "ids" })
  self:assert_equal("exists", from(ids):exists().kind)
  self:assert_equal("union", from(ids):union(ids).kind)
  self:assert_equal("union", from(orders):projection(orders.id, orders.user_id, orders.total):union(orders).kind)
end

-- Common table expressions -----------------------------------------------------------------------------------------

function T:test_a_common_table_names_a_query_and_is_used_as_a_relation_inside_with()
  local recent = query.common_table("recent", query.from(orders):selection(orders.total:greater_than(10)):projection(orders.id, orders.user_id),
    { attribute_names = { "id", "user_id" } })
  self:assert_equal("common_table", recent.kind)
  self:assert_equal(false, recent.recursive)
  local relation = recent:relation()
  local tree = from(relation)
  self:assert_equal("relation", tree.kind)
  self:assert_equal("recent", tree.name)
  self:assert_equal("recent", relation.user_id.qualifier)
  -- the reference of a common table with declared attributes is closed
  raises(self, NAME, "unknown_attribute", function() return relation.other end)
  local body = query.from(users):join(relation, relation.user_id:equals(users.id)):projection(users.email)
  local q = query.with({ recent }, body)
  self:assert_equal("with", q.kind)
  self:assert_equal(1, #q.definitions)
  self:assert_equal(recent, q.definitions[1])
  self:assert_equal(body, q.body)
  self:assert_equal(2, #q:children())
  self:assert_equal(1, q:arity())
end

function T:test_a_common_table_without_attribute_names_declares_none()
  local c = query.common_table("c", users)
  self:assert_equal(0, #c.attribute_names)
  self:assert_equal(0, #from(c:relation()).attribute_names)
  self:assert_equal("anything", c:relation().anything.name)
end

function T:test_with_refuses_a_bad_list_and_a_duplicated_name()
  local c = query.common_table("c", users)
  raises(self, EXPRESSION, "empty_list", function() query.with({}, users) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.with({ users }, users) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.with(c, users) end)
  raises(self, EXPRESSION, "not_a_query", function() query.with({ c }, 1) end)
  raises(self, NAME, "duplicate_name", function() query.with({ c, query.common_table("c", orders) }, users) end)
  self:assert_equal(2, #query.with({ c, query.common_table("d", orders) }, users).definitions)
end

function T:test_a_common_table_checks_its_name_its_definition_and_its_arity()
  raises(self, NAME, "invalid_name", function() query.common_table("", users) end)
  raises(self, EXPRESSION, "not_a_query", function() query.common_table("c", users.id) end)
  raises(self, EXPRESSION, "not_a_query", function() query.common_table("c", function() return users end) end)
  raises(self, EXPRESSION, "arity_mismatch", function() query.common_table("c", users, { attribute_names = { "a" } }) end)
  raises(self, NAME, "duplicate_name", function() query.common_table("c", users, { attribute_names = { "a", "a" } }) end)
  local err = self:assert_error(function() query.common_table("c", users, { unknown = true }) end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
end

function T:test_a_recursive_common_table_gets_a_reference_to_itself_and_is_a_union()
  local numbers = query.common_table("numbers", function(self_reference)
    local seed = query.relation("seed", { attribute_names = { "n" } })
    return query.from(seed):projection(seed.n):union_all(query.from(self_reference):projection(self_reference.n:plus(1)))
  end, { attribute_names = { "n" }, recursive = true })
  self:assert_equal(true, numbers.recursive)
  self:assert_equal("union", numbers.definition.kind)
  self:assert_equal(true, numbers.definition.all)
  self:assert_equal("numbers", numbers.definition.right.input.name)
  raises(self, EXPRESSION, "missing_attribute_names", function() query.common_table("n", users, { recursive = true }) end)
  raises(self, EXPRESSION, "invalid_recursion", function()
    query.common_table("n", function() return users end, { attribute_names = { "id", "email" }, recursive = true })
  end)
end

-- Determinism and immutability -------------------------------------------------------------------------------------

function T:test_building_never_changes_the_receiver_and_the_text_is_deterministic()
  local function build()
    local u, o = query.relation("users", { attribute_names = { "id" } }), query.relation("orders", { attribute_names = { "user_id", "total" } })
    return query.from(u):left_join(o, o.user_id:equals(u.id)):grouping(u.id):having(query.sum(o.total):greater_than(5))
      :projection(u.id, query.count():rename("n")):union_all(query.from(u):projection(u.id, 0))
  end
  self:assert_equal(tostring(build()), tostring(build()))
  self:assert_true(build() == build())
  local before = tostring(users)
  query.from(users):join(orders, true)
  query.from(users):union(users)
  self:assert_equal(before, tostring(users))
  self:assert_true(tostring(query.from(users):cross_join(orders)):find('join_type="cross"', 1, true) ~= nil)
end

function T:test_a_composed_node_is_immutable()
  local joined = query.from(users):join(orders, true)
  local mutable = joined --[[@as table]]
  for _, write in ipairs({
    function() joined.join_type = "left" end,
    function() mutable.extra = 1 end,
    function() mutable.kind = "union" end,
    function() mutable.depth = 1 end,
  }) do
    self:assert_true(core.is_instance_of(self:assert_error(write), core.ConformanceError))
  end
end

return core.finalise(T)
