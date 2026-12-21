---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- Data manipulation statements: insert, update, delete, returning (OQ-175).
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("StatementTest")

local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

local EXPRESSION, NAME, STATE = query.InvalidExpressionError, query.InvalidNameError, query.QueryStateError
local from = query.from

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

-- Insert -----------------------------------------------------------------------------------------------------------

function T:test_an_insert_holds_its_target_and_attribute_names_and_no_source_yet()
  local insert = query.insert(users, { "email", "active" })
  self:assert_equal("insert", insert.kind)
  self:assert_equal(from(users), insert.relation)
  self:assert_equal(2, #insert.attribute_names)
  self:assert_equal("active", insert.attribute_names[2])
  self:assert_equal(nil, insert.tuples)
  self:assert_equal(nil, insert.query)
  self:assert_equal(nil, insert.returning_items)
end

function T:test_values_binds_literals_as_parameters_and_keeps_null_and_default()
  local insert = query.insert(users, { "email", "active", "id" }):values({ "a@x", true, query.null }, { "b@x", false, query.default })
  self:assert_equal(2, #insert.tuples)
  local first, second = insert.tuples[1], insert.tuples[2]
  self:assert_equal("tuple", first.kind)
  self:assert_equal("parameter", first.items[1].kind)
  self:assert_equal("a@x", first.items[1].value)
  self:assert_equal("null", first.items[3].kind)
  self:assert_equal("default", second.items[3].kind)
  self:assert_equal(
    'insert(relation=relation(name="users", attribute_names=["id", "email", "active"]), attribute_names=["email", "active", "id"], '
      .. 'tuples=[tuple(items=[parameter(value="a@x"), parameter(value=true), null()]), '
      .. 'tuple(items=[parameter(value="b@x"), parameter(value=false), default()])])',
    insert:describe({ values = true }))
end

function T:test_values_does_not_change_the_receiver()
  local empty = query.insert(users, { "email" })
  local filled = empty:values({ "a" })
  self:assert_equal(nil, empty.tuples)
  self:assert_equal(1, #filled.tuples)
end

function T:test_values_accepts_expressions_and_scalar_sub_queries()
  local insert = query.insert(orders, { "user_id", "total" }):values({ query.from(users):projection(users.id):scalar(), query.raw("1 + ?", { 2 }) })
  self:assert_equal("scalar_query", insert.tuples[1].items[1].kind)
  self:assert_equal("raw", insert.tuples[1].items[2].kind)
end

function T:test_a_tuple_has_one_value_per_attribute_name()
  local insert = query.insert(users, { "email", "active" })
  local err = raises(self, EXPRESSION, "arity_mismatch", function() insert:values({ "a" }) end)
  self:assert_equal(1, err.context.tuple)
  raises(self, EXPRESSION, "arity_mismatch", function() insert:values({ "a", true }, { "a", true, 1 }) end)
  raises(self, EXPRESSION, "arity_mismatch", function() insert:values({}) end)
end

function T:test_values_refuses_nil_holes_non_tuples_and_no_tuple()
  local insert = query.insert(users, { "email", "active" })
  raises(self, EXPRESSION, "empty_list", function() insert:values() end)
  raises(self, EXPRESSION, "missing_operand", function() insert:values({ "a", nil, true }) end)
  raises(self, EXPRESSION, "invalid_operand", function() insert:values("a", "b") end)
  raises(self, EXPRESSION, "invalid_operand", function() insert:values(users.id) end)
  raises(self, EXPRESSION, "invalid_operand", function() insert:values({ "a", {} }) end)
end

function T:test_values_refuses_attributes_aggregates_and_order_keys()
  local insert = query.insert(users, { "email" })
  raises(self, EXPRESSION, "attribute_in_values", function() insert:values({ users.email }) end)
  raises(self, EXPRESSION, "aggregate_misplaced", function() insert:values({ query.count() }) end)
  raises(self, EXPRESSION, "invalid_operand", function() insert:values({ users.email:ascending() }) end)
  raises(self, EXPRESSION, "non_finite_number", function() insert:values({ 0 / 0 }) end)
end

function T:test_the_source_of_an_insert_is_set_once()
  local insert = query.insert(users, { "email" }):values({ "a" })
  raises(self, STATE, "source_already_set", function() insert:values({ "b" }) end)
  raises(self, STATE, "source_already_set", function() insert:from(query.from(users):projection(users.email)) end)
  local selected = query.insert(users, { "email" }):from(query.from(users):projection(users.email))
  raises(self, STATE, "source_already_set", function() selected:values({ "b" }) end)
end

function T:test_from_takes_a_query_and_checks_the_arity_when_known()
  local insert = query.insert(orders, { "user_id", "total" }):from(query.from(users):projection(users.id, users.active))
  self:assert_equal("projection", insert.query.kind)
  self:assert_equal(nil, insert.tuples)
  raises(self, EXPRESSION, "arity_mismatch", function() query.insert(orders, { "user_id" }):from(query.from(users):projection(users.id, users.email)) end)
  -- unknown arity (a relation without declared attributes) is left to the database
  self:assert_equal("relation", query.insert(orders, { "user_id" }):from(query.relation("t")).query.kind)
  raises(self, EXPRESSION, "not_a_query", function() query.insert(orders, { "user_id" }):from(users.id) end)
  raises(self, EXPRESSION, "not_a_query", function() query.insert(orders, { "user_id" }):from(nil) end)
end

function T:test_insert_select_with_a_common_table_expression_is_a_query_source()
  local recent = query.common_table("recent", query.from(orders):projection(orders.id), { attribute_names = { "id" } })
  local reference = recent:relation()
  local body = query.with({ recent }, from(reference):projection(reference.id))
  self:assert_equal("with", query.insert(orders, { "id" }):from(body).query.kind)
end

function T:test_the_target_of_an_insert_is_a_relation_without_alias_with_distinct_names()
  raises(self, EXPRESSION, "not_a_relation", function() query.insert(query.from(users):selection(users.active), { "email" }) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.insert("users", { "email" }) end)
  raises(self, EXPRESSION, "aliased_target", function() query.insert(query.relation("users", { alias = "u" }), { "email" }) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.insert(query.relation(from(users):limit(1), { alias = "d" }), { "email" }) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.insert(from(users), { "email" }) end)
  raises(self, EXPRESSION, "empty_list", function() query.insert(users, {}) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.insert(users, "email") end)
  raises(self, EXPRESSION, "invalid_operand", function() query.insert(users) end)
  raises(self, NAME, "invalid_name", function() query.insert(users, { "" }) end)
  raises(self, NAME, "duplicate_name", function() query.insert(users, { "email", "email" }) end)
end

function T:test_an_insert_walks_its_parameters_in_text_order()
  local insert = query.insert(users, { "email", "active" }):values({ "a", true }, { "b", false })
    :returning(users.id)
  local values = {}
  local function visit(n)
    if n.kind == "parameter" then values[#values + 1] = n.value end
    for _, child in ipairs(n:children()) do visit(child) end
  end
  visit(insert)
  self:assert_equal("a,true,b,false", table.concat({ tostring(values[1]), tostring(values[2]), tostring(values[3]), tostring(values[4]) }, ","))
end

-- Update -----------------------------------------------------------------------------------------------------------

function T:test_an_update_holds_assignments_sorted_by_attribute_name_with_literals_bound()
  local update = query.update(users, { email = "a@x", active = false, id = query.default })
  self:assert_equal("update", update.kind)
  self:assert_equal(3, #update.assignments)
  self:assert_equal("active", update.assignments[1].name)
  self:assert_equal("email", update.assignments[2].name)
  self:assert_equal("assignment", update.assignments[1].kind)
  self:assert_equal("parameter", update.assignments[2].value.kind)
  self:assert_equal("default", update.assignments[3].value.kind)
  self:assert_equal(false, update.covers_all)
  self:assert_equal(nil, update.predicate)
  self:assert_equal(tostring(update), tostring(query.update(users, { id = query.default, active = false, email = "a@x" })))
end

function T:test_an_assignment_can_read_the_target_and_set_null()
  local update = query.update(orders, { total = orders.total:plus(1), user_id = query.null })
  self:assert_equal("null", update.assignments[2].value.kind)
  self:assert_equal("arithmetic", update.assignments[1].value.kind)
end

function T:test_assignments_are_a_non_empty_map_of_names_to_values()
  raises(self, EXPRESSION, "empty_list", function() query.update(users, {}) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.update(users, "email") end)
  raises(self, EXPRESSION, "invalid_operand", function() query.update(users, { "a@x" }) end)
  raises(self, NAME, "invalid_name", function() query.update(users, { [""] = 1 }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.update(users, { email = {} }) end)
  raises(self, EXPRESSION, "aggregate_misplaced", function() query.update(users, { id = query.count() }) end)
  raises(self, EXPRESSION, "unknown_qualifier", function() query.update(users, { id = orders.id }) end)
end

function T:test_the_target_of_an_update_is_a_relation_possibly_renamed()
  raises(self, EXPRESSION, "not_a_relation", function() query.update(query.from(users):selection(users.active), { id = 1 }) end)
  local aliased = query.relation("users", { attribute_names = { "id", "email", "active" }, alias = "u" })
  local update = query.update(aliased, { email = aliased.email:plus("x") }):where(aliased.id:equals(1))
  self:assert_equal("u", update.relation.alias)
  raises(self, EXPRESSION, "unknown_qualifier", function() query.update(aliased, { id = 1 }):where(users.id:equals(1)) end)
end

function T:test_where_sets_the_predicate_once_and_does_not_change_the_receiver()
  local base = query.update(users, { active = false })
  local scoped = base:where(users.id:equals(7))
  self:assert_equal(nil, base.predicate)
  self:assert_equal("comparison", scoped.predicate.kind)
  self:assert_equal(false, scoped.covers_all)
  raises(self, STATE, "where_already_set", function() scoped:where(users.id:equals(8)) end)
  raises(self, EXPRESSION, "not_a_predicate", function() base:where(users.id:plus(1)) end)
  raises(self, EXPRESSION, "missing_operand", function() base:where(nil) end)
  raises(self, EXPRESSION, "aggregate_misplaced", function() base:where(query.count():greater_than(1)) end)
  raises(self, EXPRESSION, "unknown_qualifier", function() base:where(orders.id:equals(1)) end)
end

function T:test_where_accepts_a_sub_query_that_reads_other_relations()
  local update = query.update(users, { active = false }):where(users.id:in_query(query.from(orders):projection(orders.user_id)))
  self:assert_equal("in_query", update.predicate.kind)
end

function T:test_unrestricted_is_the_explicit_form_of_an_unrestricted_update_or_delete()
  local update = query.update(users, { active = false }):unrestricted()
  self:assert_equal(true, update.covers_all)
  self:assert_equal(nil, update.predicate)
  raises(self, STATE, "conflicting_scope", function() update:where(users.id:equals(1)) end)
  raises(self, STATE, "conflicting_scope", function()
    query.update(users, { active = false }):where(users.id:equals(1)):unrestricted()
  end)
  local delete = query.delete(users):unrestricted()
  self:assert_equal(true, delete.covers_all)
  raises(self, STATE, "conflicting_scope", function() delete:where(users.id:equals(1)) end)
  raises(self, STATE, "conflicting_scope", function() query.delete(users):where(users.id:equals(1)):unrestricted() end)
end

function T:test_a_statement_without_scope_is_never_made_to_look_scoped()
  local update, delete = query.update(users, { active = false }), query.delete(users)
  self:assert_equal(false, update.covers_all)
  self:assert_equal(nil, update.predicate)
  self:assert_equal(false, delete.covers_all)
  self:assert_equal(nil, delete.predicate)
end

-- Delete -----------------------------------------------------------------------------------------------------------

function T:test_a_delete_holds_its_target_predicate_and_returning()
  local delete = query.delete(users):where(users.active:equals(false)):returning(users.id)
  self:assert_equal("delete", delete.kind)
  self:assert_equal(from(users), delete.relation)
  self:assert_equal("comparison", delete.predicate.kind)
  self:assert_equal(1, #delete.returning_items)
  self:assert_equal(
    'delete(relation=relation(name="users", attribute_names=["id", "email", "active"]), '
      .. 'predicate=comparison(operator="equals", left=attribute(qualifier="users", name="active"), right=parameter(value=false)), '
      .. 'covers_all=false, returning_items=[attribute(qualifier="users", name="id")])',
    delete:describe({ values = true }))
end

function T:test_the_target_of_a_delete_is_a_relation()
  raises(self, EXPRESSION, "not_a_relation", function() query.delete(query.from(users):limit(1)) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.delete() end)
  local aliased = query.relation("users", { attribute_names = { "id", "email", "active" }, alias = "u" })
  self:assert_equal("u", query.delete(aliased):where(aliased.id:equals(1)).relation.alias)
end

-- Returning --------------------------------------------------------------------------------------------------------

function T:test_returning_takes_attributes_and_expressions_on_the_three_statements()
  local insert = query.insert(users, { "email" }):values({ "a" }):returning(users.id, users.email:rename("mail"), 1)
  self:assert_equal(3, #insert.returning_items)
  self:assert_equal("rename", insert.returning_items[2].kind)
  self:assert_equal("parameter", insert.returning_items[3].kind)
  local update = query.update(users, { active = true }):where(users.id:equals(1)):returning(users.id)
  self:assert_equal("attribute", update.returning_items[1].kind)
  local delete = query.delete(users):unrestricted():returning(users.id:plus(1))
  self:assert_equal("arithmetic", delete.returning_items[1].kind)
end

function T:test_returning_can_come_before_the_scope_and_keeps_it()
  local update = query.update(users, { active = true }):returning(users.id):where(users.id:equals(1))
  self:assert_equal(1, #update.returning_items)
  self:assert_equal("comparison", update.predicate.kind)
end

function T:test_returning_is_set_once_and_its_items_are_checked()
  local update = query.update(users, { active = true }):returning(users.id)
  raises(self, STATE, "returning_already_set", function() update:returning(users.email) end)
  raises(self, EXPRESSION, "empty_list", function() query.delete(users):returning() end)
  raises(self, EXPRESSION, "aggregate_misplaced", function() query.delete(users):returning(query.count()) end)
  raises(self, EXPRESSION, "unknown_qualifier", function() query.delete(users):returning(orders.id) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.delete(users):returning(users.id:ascending()) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.delete(users):returning(query.default) end)
  raises(self, EXPRESSION, "missing_operand", function() query.delete(users):returning(nil) end)
end

-- check -------------------------------------------------------------------------------------------------------------

function T:test_check_refuses_an_insert_without_source_and_returns_a_complete_one()
  local insert = query.insert(users, { "email" })
  local err = raises(self, EXPRESSION, "incomplete_statement", function() insert:check() end)
  self:assert_equal("source", err.context.missing)
  self:assert_true(err.message:find("values", 1, true) ~= nil, err.message)
  local with_values = insert:values({ "a" })
  self:assert_true(rawequal(with_values, with_values:check()))
  local with_query = insert:from(query.from(users):projection(users.email))
  self:assert_true(rawequal(with_query, with_query:check()))
  -- returning does not make an insert complete
  raises(self, EXPRESSION, "incomplete_statement", function() insert:returning(users.id):check() end)
end

function T:test_check_refuses_an_update_or_a_delete_with_neither_where_nor_unrestricted()
  for _, statement in ipairs({ query.update(users, { active = false }), query.delete(users) }) do
    local err = raises(self, EXPRESSION, "incomplete_statement", function() statement:check() end)
    self:assert_equal("where", err.context.missing)
    self:assert_true(err.message:find("unrestricted", 1, true) ~= nil, err.message)
    local scoped = statement:where(users.id:equals(1))
    self:assert_true(rawequal(scoped, scoped:check()))
    local unrestricted = statement:unrestricted()
    self:assert_true(rawequal(unrestricted, unrestricted:check()))
  end
end

function T:test_the_unrestricted_method_is_not_shadowed_by_a_field()
  for _, statement in ipairs({ query.update(users, { active = false }), query.delete(users) }) do
    self:assert_equal("function", type(statement.unrestricted))
    self:assert_equal(false, statement.covers_all)
    self:assert_equal(true, statement:unrestricted().covers_all)
    self:assert_equal("function", type(statement:unrestricted().unrestricted))
  end
end

function T:test_check_of_a_definition_returns_it_because_a_definition_is_complete_by_construction()
  local drop = query.definition.drop_relation("users")
  self:assert_true(rawequal(drop, drop:check()))
end

-- State errors -------------------------------------------------------------------------------------------------------

function T:test_a_builder_called_in_the_wrong_state_raises_a_query_state_error_that_is_a_core_state_error()
  local sample = query.QueryStateError("sample")
  self:assert_true(core.is_instance_of(sample, core.StateError))
  self:assert_true(core.is_instance_of(sample, core.PreconditionError))
  self:assert_false(core.is_instance_of(sample, core.ArgumentError))
  local calls = {
    { "source_already_set", function() query.insert(users, { "email" }):values({ "a" }):values({ "b" }) end },
    { "where_already_set", function() query.delete(users):where(users.id:equals(1)):where(users.id:equals(2)) end },
    { "returning_already_set", function() query.delete(users):returning(users.id):returning(users.id) end },
    { "conflicting_scope", function() query.delete(users):unrestricted():where(users.id:equals(1)) end },
  }
  for _, case in ipairs(calls) do
    local err = raises(self, STATE, case[1], case[2])
    self:assert_true(core.is_instance_of(err, core.StateError))
    self:assert_equal("string", type(err.context.operation))
  end
  -- an invalid argument stays an argument error
  local err = self:assert_error(function() query.delete(users):where(users.id:plus(1)) end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

-- Statements are not queries ---------------------------------------------------------------------------------------

function T:test_statements_are_nodes_that_are_not_queries()
  local delete = query.delete(users):unrestricted()
  self:assert_true(core.is_instance_of(delete, query.Node))
  self:assert_true(core.is_instance_of(delete, query.Statement))
  self:assert_false(core.is_instance_of(delete, query.QueryExpression))
  self:assert_false(core.is_instance_of(delete, query.Expression))
  self:assert_equal(nil, delete.is_query)
  self:assert_equal(true, delete.is_statement)
  self:assert_equal(nil, from(users).is_statement)
end

function T:test_a_statement_is_refused_wherever_a_query_is_expected()
  local delete = query.delete(users):unrestricted():returning(users.id)
  local insert = query.insert(users, { "email" }):values({ "a" }):returning(users.email)
  raises(self, EXPRESSION, "not_a_query", function() query.from(users):join(delete, true) end)
  raises(self, EXPRESSION, "not_a_query", function() query.from(users):union(insert) end)
  raises(self, EXPRESSION, "not_a_query", function() query.common_table("gone", delete) end)
  raises(self, EXPRESSION, "not_a_query", function() query.with({ query.common_table("c", users) }, delete) end)
  raises(self, EXPRESSION, "not_a_query", function() query.relation(delete, { alias = "gone" }) end)
  raises(self, EXPRESSION, "not_a_query", function() users.id:in_query(insert) end)
  raises(self, EXPRESSION, "not_a_query", function() query.insert(users, { "email" }):from(delete) end)
  local err = self:assert_error(function() query.from(users):join(delete, true) end)
  self:assert_true(err.message:find("delete node", 1, true) ~= nil, err.message)
end

function T:test_a_statement_is_not_an_operand_or_a_selection_predicate()
  local delete = query.delete(users):unrestricted()
  raises(self, EXPRESSION, "invalid_operand", function() users.id:equals(delete) end)
  raises(self, EXPRESSION, "not_a_predicate", function() query.from(users):selection(delete) end)
end

function T:test_default_is_a_marker_that_only_values_and_assignments_take()
  self:assert_equal("default", query.default.kind)
  self:assert_false(core.is_instance_of(query.default, query.Expression))
  raises(self, EXPRESSION, "invalid_operand", function() users.id:equals(query.default) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.from(users):projection(query.default) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.parameter(query.default) end)
end

function T:test_statements_are_visited_by_kind_and_immutable()
  local update = query.update(users, { active = true }):where(users.id:equals(1))
  local seen = update:accept({ update = function(_, n) return n.kind end })
  self:assert_equal("update", seen)
  local err = self:assert_error(function() query.delete(users):accept({}) end)
  self:assert_true(core.is_instance_of(err, query.UnsupportedNodeError))
  for _, write in ipairs({
    function() update.covers_all = true end,
    function() update.assignments[1] = 1 end,
  }) do
    self:assert_true(core.is_instance_of(self:assert_error(write), core.ConformanceError))
  end
end

return core.finalise(T)
