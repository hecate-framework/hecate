---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch  -- the tests pass invalid arguments on purpose
-- Relations and the operators of the relational algebra: selection, projection, rename, ordering, limit, offset, distinct.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("QueryExpressionTest")

local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

function T:test_a_relation_has_a_name_and_no_alias()
  local users = query.relation("users")
  self:assert_equal("relation", users.kind)
  self:assert_equal("users", users.name)
  self:assert_equal(nil, users.alias)
  self:assert_equal(nil, users.database_schema)
  self:assert_equal(0, #users.attribute_names)
end

function T:test_declared_attributes_are_read_as_fields_and_qualified_by_the_relation_name()
  local users = query.relation("users", { "id", "email" })
  self:assert_equal("attribute", users.id.kind)
  self:assert_equal("users", users.id.qualifier)
  self:assert_equal("id", users.id.name)
  self:assert_equal(2, #users.attribute_names)
  self:assert_equal("email", users.attribute_names[2])
  self:assert_equal(nil, users.unknown)
end

function T:test_attribute_reads_any_name_declared_or_not()
  local users = query.relation("users")
  local attribute = users:attribute("created_at")
  self:assert_equal("users", attribute.qualifier)
  self:assert_equal("created_at", attribute.name)
  self:assert_equal(users:attribute("created_at"), attribute)
end

function T:test_a_relation_can_be_qualified_by_a_database_schema()
  local users = query.relation("users", { "id" }, { database_schema = "public" })
  self:assert_equal("public", users.database_schema)
  self:assert_equal("users", users.id.qualifier)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("users", nil, { database_schema = "" }) end)
  local err = self:assert_error(function() query.relation("users", nil, { schema = "public" }) end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
end

function T:test_names_are_non_empty_strings_without_nul()
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("") end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation(nil) end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("a\0b") end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("users", { 5 }) end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("users"):attribute("") end)
end

function T:test_a_duplicated_attribute_name_is_refused()
  raises(self, query.InvalidNameError, "duplicate_name", function() query.relation("users", { "id", "id" }) end)
end

function T:test_an_attribute_named_like_a_member_of_the_relation_is_refused_and_attribute_reads_it()
  raises(self, query.InvalidNameError, "reserved_name", function() query.relation("users", { "name" }) end)
  raises(self, query.InvalidNameError, "reserved_name", function() query.relation("users", { "selection" }) end)
  local users = query.relation("users")
  self:assert_equal("name", users:attribute("name").name)
end

function T:test_rename_gives_an_alias_that_qualifies_its_attributes()
  local users = query.relation("users", { "id" })
  local u = users:rename("u")
  self:assert_equal("relation", u.kind)
  self:assert_equal("users", u.name)
  self:assert_equal("u", u.alias)
  self:assert_equal("u", u.id.qualifier)
  self:assert_equal("users", users.id.qualifier)
  self:assert_equal(nil, users.alias)
  self:assert_equal("v", u:rename("v").id.qualifier)
  raises(self, query.InvalidNameError, "invalid_name", function() users:rename(3) end)
end

function T:test_selection_wraps_its_input_and_the_predicate()
  local users = query.relation("users", { "id", "active" })
  local predicate = users.active:equals(true)
  local q = users:selection(predicate)
  self:assert_equal("selection", q.kind)
  self:assert_equal(users, q.input)
  self:assert_equal(predicate, q.predicate)
end

function T:test_selection_refuses_a_value_that_is_not_a_predicate()
  local users = query.relation("users", { "id" })
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() users:selection(users.id:plus(1)) end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() users:selection(5) end)
  raises(self, query.InvalidExpressionError, "missing_operand", function() users:selection(nil) end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() users:selection(users:distinct()) end)
end

function T:test_projection_lists_its_items_in_order()
  local users = query.relation("users", { "id", "email" })
  local q = users:projection(users.id, users.email:rename("mail"))
  self:assert_equal("projection", q.kind)
  self:assert_equal(2, #q.items)
  self:assert_equal("id", q.items[1].name)
  self:assert_equal("rename", q.items[2].kind)
end

function T:test_projection_needs_an_item_and_refuses_an_order_key()
  local users = query.relation("users", { "id" })
  raises(self, query.InvalidExpressionError, "empty_list", function() users:projection() end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() users:projection(users.id:ascending()) end)
  raises(self, query.InvalidExpressionError, "missing_operand", function() users:projection(users.id, nil) end)
end

function T:test_ordering_takes_order_keys_and_treats_an_expression_as_ascending()
  local users = query.relation("users", { "id", "created_at" })
  local q = users:ordering(users.created_at:descending("last"), users.id)
  self:assert_equal("ordering", q.kind)
  self:assert_equal(2, #q.keys)
  self:assert_equal("descending", q.keys[1].direction)
  self:assert_equal("last", q.keys[1].nulls)
  self:assert_equal("ascending", q.keys[2].direction)
  self:assert_equal("attribute", q.keys[2].operand.kind)
  raises(self, query.InvalidExpressionError, "empty_list", function() users:ordering() end)
end

function T:test_limit_and_offset_take_a_non_negative_integer()
  local users = query.relation("users")
  self:assert_equal(20, users:limit(20).count)
  self:assert_equal("limit", users:limit(20).kind)
  self:assert_equal(0, users:offset(0).count)
  self:assert_equal("offset", users:offset(5).kind)
  for _, bad in ipairs({ -1, 1.5, "3", math.huge }) do
    raises(self, query.InvalidExpressionError, "invalid_count", function() users:limit(bad) end)
    raises(self, query.InvalidExpressionError, "invalid_count", function() users:offset(bad) end)
  end
  raises(self, query.InvalidExpressionError, "invalid_count", function() users:limit(nil) end)
end

function T:test_distinct_wraps_its_input()
  local users = query.relation("users", { "id" })
  local q = users:projection(users.id):distinct()
  self:assert_equal("distinct", q.kind)
  self:assert_equal("projection", q.input.kind)
end

function T:test_the_specification_example_builds_the_expected_tree()
  local users = query.relation("users", { "id", "email", "active", "created_at" })
  local q = users
    :selection(users.active:equals(true))
    :projection(users.id, users.email)
    :ordering(users.created_at:descending())
    :limit(20)
  self:assert_equal(
    'limit(input=ordering(input=projection(input=selection(input=relation(name="users", attribute_names=["id", "email", '
      .. '"active", "created_at"]), predicate=comparison(operator="equals", left=attribute(qualifier="users", '
      .. 'name="active"), right=parameter(value=true))), items=[attribute(qualifier="users", name="id"), '
      .. 'attribute(qualifier="users", name="email")]), keys=[order_key(operand=attribute(qualifier="users", '
      .. 'name="created_at"), direction="descending")]), count=20)',
    q:describe({ values = true }))
end

function T:test_every_operator_returns_a_new_value_and_leaves_its_receiver_unchanged()
  local users = query.relation("users", { "id" })
  local before = tostring(users)
  local derived = {
    users:selection(users.id:equals(1)), users:projection(users.id), users:ordering(users.id), users:limit(1),
    users:offset(1), users:distinct(), users:rename("u"),
  }
  for _, value in ipairs(derived) do self:assert_false(rawequal(users, value)) end
  self:assert_equal(before, tostring(users))
  self:assert_equal("relation", users.kind)
  local err = self:assert_error(function() users.name = "other" end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError))
  err = self:assert_error(function() users.attribute_names[1] = "x" end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError))
end

function T:test_a_derived_expression_shares_nothing_mutable_with_the_next_one()
  local users = query.relation("users", { "id" })
  local base = users:selection(users.id:greater_than(1))
  local first = base:limit(1)
  local second = base:limit(2)
  self:assert_equal(1, first.count)
  self:assert_equal(2, second.count)
  self:assert_equal(base, first.input)
  self:assert_equal(base, second.input)
end

function T:test_the_same_construction_twice_gives_equal_values_and_the_same_text()
  local function build()
    local users = query.relation("users", { "id", "age" })
    return users:selection(users.age:between(1, 9)):projection(users.id):ordering(users.id:descending()):limit(3):offset(6)
  end
  self:assert_equal(tostring(build()), tostring(build()))
  self:assert_true(build() == build())
end

function T:test_selection_is_the_where_clause_and_projection_the_select_list_of_the_relational_algebra()
  -- documented correspondence (docs/glossary.md, "Relational algebra and SQL"): the node kinds are the algebra's names
  local users = query.relation("users", { "id" })
  self:assert_equal("selection", users:selection(users.id:equals(1)).kind)
  self:assert_equal("projection", users:projection(users.id).kind)
end

return core.finalise(T)
