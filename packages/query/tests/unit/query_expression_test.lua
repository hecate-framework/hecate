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

local function from(namespace) return query.from(namespace) end

function T:test_a_relation_is_a_namespace_and_from_gives_the_node_behind_it()
  local users = query.relation("users")
  self:assert_equal("table", type(users))
  self:assert_false(core.is_instance_of(users, query.Node))
  local tree = query.from(users)
  self:assert_equal("relation", tree.kind)
  self:assert_equal("users", tree.name)
  self:assert_equal(nil, tree.alias)
  self:assert_equal(nil, tree.database_schema)
  self:assert_equal(0, #tree.attribute_names)
  self:assert_true(core.is_instance_of(tree, query.nodes.Relation))
  self:assert_equal(tree, query.from(users))
end

function T:test_a_namespace_has_no_member_so_every_name_is_an_attribute()
  local author = query.relation("author")
  for _, name in ipairs({ "name", "kind", "alias", "limit", "selection", "database_schema", "attribute_names", "depth", "children",
    "accept", "describe", "__index", "from", "projection" }) do
    local attribute = author[name]
    self:assert_equal("attribute", attribute.kind)
    self:assert_equal("author", attribute.qualifier)
    self:assert_equal(name, attribute.name)
  end
  self:assert_equal("end", author["end"].name)
  self:assert_equal("Un ïcode", author["Un ïcode"].name)
  -- the attribute is cached: the same value every time
  self:assert_true(rawequal(author.name, author.name))
  self:assert_false(rawequal(author.name, author.kind))
end

function T:test_a_namespace_cannot_be_written_and_holds_nothing_but_attributes()
  local users = query.relation("users", { attribute_names = { "id" } })
  local err = self:assert_error(function() users.id = 1 end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError), tostring(err))
  err = self:assert_error(function() users.other = 1 end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError), tostring(err))
  local count = 0
  for name, attribute in pairs(users) do
    count = count + 1
    self:assert_equal("id", name)
    self:assert_equal("attribute", attribute.kind)
  end
  self:assert_equal(1, count)
end

function T:test_the_node_is_not_reachable_from_the_namespace_except_through_from()
  local users = query.relation("users")
  self:assert_equal("attribute", users.kind.kind)
  self:assert_equal("attribute", users.input.kind)
  self:assert_equal(nil, rawget(users, "kind"))
  self:assert_equal("relation", from(users).kind)
  raises(self, query.InvalidExpressionError, "not_a_relation", function() query.from(from(users)) end)
  raises(self, query.InvalidExpressionError, "not_a_relation", function() query.from("users") end)
  raises(self, query.InvalidExpressionError, "not_a_relation", function() query.from(nil) end)
  raises(self, query.InvalidExpressionError, "not_a_relation", function() query.from(users.id) end)
end

function T:test_a_namespace_is_not_a_value_and_the_message_says_so()
  local users = query.relation("users")
  local err = raises(self, query.InvalidExpressionError, "invalid_operand", function() users.id:equals(users) end)
  self:assert_true(err.message:find("namespace", 1, true) ~= nil, err.message)
end

function T:test_the_text_of_a_namespace_is_the_text_of_its_node_and_never_a_value()
  local users = query.relation("users", { attribute_names = { "id" }, alias = "u" })
  self:assert_equal('relation(name="users", alias="u", attribute_names=["id"])', tostring(users))
end

function T:test_a_namespace_with_attribute_names_is_closed_and_an_unknown_attribute_raises()
  local users = query.relation("users", { attribute_names = { "id", "email" } })
  self:assert_equal("attribute", users.id.kind)
  self:assert_equal("users", users.id.qualifier)
  self:assert_equal("id", users.id.name)
  local tree = from(users)
  self:assert_equal(2, #tree.attribute_names)
  self:assert_equal("email", tree.attribute_names[2])
  local err = raises(self, query.InvalidNameError, "unknown_attribute", function() return users.unknown end)
  self:assert_true(err.message:find("id, email", 1, true) ~= nil, err.message)
  self:assert_equal("unknown", err.context.value)
  raises(self, query.InvalidNameError, "unknown_attribute", function() return users["end"] end)
  -- a name that is not valid is refused as a name first
  raises(self, query.InvalidNameError, "invalid_name", function() return users[""] end)
  -- a key that is not a string is no attribute name: it reads nil (a debugger probes integer keys)
  self:assert_equal(nil, users[1])
  self:assert_equal(nil, users[true])
  self:assert_equal(nil, users[{}])
end

function T:test_a_namespace_without_attribute_names_is_open()
  local users = query.relation("users")
  local attribute = users.created_at
  self:assert_equal("users", attribute.qualifier)
  self:assert_equal("created_at", attribute.name)
  self:assert_true(rawequal(users.created_at, attribute))
  raises(self, query.InvalidNameError, "invalid_name", function() return users[""] end)
  raises(self, query.InvalidNameError, "invalid_name", function() return users["a\0b"] end)
  self:assert_equal(nil, users[true])
  self:assert_equal(nil, users[2.5])
end

function T:test_a_relation_can_be_qualified_by_a_database_schema()
  local users = query.relation("users", { attribute_names = { "id" }, database_schema = "public" })
  self:assert_equal("public", from(users).database_schema)
  self:assert_equal("users", users.id.qualifier)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("users", { database_schema = "" }) end)
  local err = self:assert_error(function() query.relation("users", { schema = "public" }) end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError), tostring(err))
  self:assert_equal("unknown_option", err.context.reason)
end

function T:test_names_are_non_empty_strings_without_nul()
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("") end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation(nil) end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("a\0b") end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("users", { attribute_names = { 5 } }) end)
  raises(self, query.InvalidNameError, "invalid_name", function() return query.relation("users")[""] end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation("users", { alias = "" }) end)
end

function T:test_the_attribute_names_option_is_a_non_empty_array_of_distinct_names()
  raises(self, query.InvalidNameError, "duplicate_name", function() query.relation("users", { attribute_names = { "id", "id" } }) end)
  raises(self, query.InvalidExpressionError, "empty_list", function() query.relation("users", { attribute_names = {} }) end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() query.relation("users", { attribute_names = "id" }) end)
  raises(self, query.InvalidExpressionError, "missing_operand", function() query.relation("users", { attribute_names = { "a", nil, "c" } }) end)
end

function T:test_the_names_of_the_relational_vocabulary_are_attributes_like_any_other()
  -- no reserved name: `name`, `selection`, `kind`, `alias` are columns of a relation as good as `id`
  local people = query.relation("people", { attribute_names = { "name", "selection", "kind", "alias", "limit", "end" } })
  self:assert_equal("name", people.name.name)
  self:assert_equal("selection", people.selection.name)
  self:assert_equal("kind", people.kind.name)
  self:assert_equal("limit", people.limit.name)
  self:assert_equal("end", people["end"].name)
  local q = from(people):selection(people.name:equals("x")):projection(people.kind, people.alias)
  self:assert_equal("projection", q.kind)
end

function T:test_a_derived_table_is_a_query_with_a_required_alias_and_its_attributes_are_qualified_by_it()
  local orders = query.relation("orders", { attribute_names = { "total" } })
  local base = from(orders):selection(orders.total:greater_than(0))
  local big = query.relation(base, { alias = "big" })
  local tree = from(big)
  self:assert_equal("renamed_query", tree.kind)
  self:assert_equal(base, tree.input)
  self:assert_equal("big", tree.alias)
  self:assert_equal("big", big.total.qualifier)
  self:assert_equal("total", big.total.name)
  -- the attributes keep the names the sub-query gives: the namespace is open unless it is declared
  self:assert_equal("anything", big.anything.name)
  raises(self, query.InvalidExpressionError, "unnamed_input", function() query.relation(base) end)
  raises(self, query.InvalidExpressionError, "unnamed_input", function() query.relation(base, {}) end)
  raises(self, query.InvalidNameError, "invalid_name", function() query.relation(base, { alias = "" }) end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() query.relation(base, { alias = "b", database_schema = "s" }) end)
  raises(self, query.InvalidExpressionError, "not_a_query", function() query.relation(orders.total, { alias = "x" }) end)
  raises(self, query.InvalidExpressionError, "not_a_query", function() query.relation(orders, { alias = "x" }) end)
  local closed = query.relation(base, { alias = "c", attribute_names = { "total" } })
  raises(self, query.InvalidNameError, "unknown_attribute", function() return closed.other end)
end

function T:test_an_alias_qualifies_the_attributes_of_a_relation()
  local users = query.relation("users", { attribute_names = { "id" } })
  local u = query.relation("users", { attribute_names = { "id" }, alias = "u" })
  local tree = from(u)
  self:assert_equal("relation", tree.kind)
  self:assert_equal("users", tree.name)
  self:assert_equal("u", tree.alias)
  self:assert_equal("u", u.id.qualifier)
  self:assert_equal("users", users.id.qualifier)
  self:assert_equal(nil, from(users).alias)
end

function T:test_selection_wraps_its_input_and_the_predicate()
  local users = query.relation("users", { attribute_names = { "id", "active" } })
  local predicate = users.active:equals(true)
  local q = query.from(users):selection(predicate)
  self:assert_equal("selection", q.kind)
  self:assert_equal(query.from(users), q.input)
  self:assert_equal(predicate, q.predicate)
end

function T:test_selection_refuses_a_value_that_is_not_a_predicate()
  local users = query.relation("users", { attribute_names = { "id" } })
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.from(users):selection(users.id:plus(1)) end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.from(users):selection(5) end)
  raises(self, query.InvalidExpressionError, "missing_operand", function() query.from(users):selection(nil) end)
  raises(self, query.InvalidExpressionError, "not_a_predicate", function() query.from(users):selection(query.from(users):distinct()) end)
end

function T:test_projection_lists_its_items_in_order()
  local users = query.relation("users", { attribute_names = { "id", "email" } })
  local q = query.from(users):projection(users.id, users.email:rename("mail"))
  self:assert_equal("projection", q.kind)
  self:assert_equal(2, #q.items)
  self:assert_equal("id", q.items[1].name)
  self:assert_equal("rename", q.items[2].kind)
end

function T:test_projection_needs_an_item_and_refuses_an_order_key()
  local users = query.relation("users", { attribute_names = { "id" } })
  raises(self, query.InvalidExpressionError, "empty_list", function() query.from(users):projection() end)
  raises(self, query.InvalidExpressionError, "invalid_operand", function() query.from(users):projection(users.id:ascending()) end)
  raises(self, query.InvalidExpressionError, "missing_operand", function() query.from(users):projection(users.id, nil) end)
end

function T:test_ordering_takes_order_keys_and_treats_an_expression_as_ascending()
  local users = query.relation("users", { attribute_names = { "id", "created_at" } })
  local q = query.from(users):ordering(users.created_at:descending("last"), users.id)
  self:assert_equal("ordering", q.kind)
  self:assert_equal(2, #q.keys)
  self:assert_equal("descending", q.keys[1].direction)
  self:assert_equal("last", q.keys[1].nulls)
  self:assert_equal("ascending", q.keys[2].direction)
  self:assert_equal("attribute", q.keys[2].operand.kind)
  raises(self, query.InvalidExpressionError, "empty_list", function() query.from(users):ordering() end)
end

function T:test_an_ordering_directly_on_an_ordering_is_refused_with_a_hint()
  local users = query.relation("users", { attribute_names = { "id", "age" } })
  local ordered = query.from(users):ordering(users.age)
  local err = raises(self, query.InvalidExpressionError, "ordering_of_ordering", function() ordered:ordering(users.id) end)
  self:assert_true(err.message:find("give all the keys to one ordering(...) call", 1, true) ~= nil, err.message)
  -- one call with every key is the way
  self:assert_equal(2, #query.from(users):ordering(users.age, users.id).keys)
  -- anything between the two orderings makes it a different query
  self:assert_equal("ordering", ordered:limit(5):ordering(users.id).kind)
  self:assert_equal("ordering", ordered:projection(users.id):ordering(users.id).kind)
end

function T:test_an_offset_directly_on_a_limit_is_refused_with_a_hint_and_the_other_order_is_accepted()
  local users = query.relation("users")
  local err = raises(self, query.InvalidExpressionError, "offset_of_limit", function() query.from(users):limit(10):offset(5) end)
  self:assert_true(err.message:find("offset(m):limit(n)", 1, true) ~= nil, err.message)
  local page = query.from(users):offset(5):limit(10)
  self:assert_equal("limit", page.kind)
  self:assert_equal("offset", page.input.kind)
  self:assert_equal("offset", query.from(users):limit(10):projection(users.id):offset(5).kind)
  -- a failing count is still reported first for a bad count
  raises(self, query.InvalidExpressionError, "invalid_count", function() query.from(users):limit(10):offset(-1) end)
end

function T:test_a_selection_after_a_limit_or_a_grouping_is_still_allowed()
  local users = query.relation("users", { attribute_names = { "id", "age" } })
  self:assert_equal("selection", query.from(users):limit(3):selection(users.id:equals(1)).kind)
  self:assert_equal("selection", query.from(users):grouping(users.age):selection(users.id:equals(1)).kind)
end

function T:test_limit_and_offset_take_a_non_negative_integer()
  local users = query.relation("users")
  self:assert_equal(20, query.from(users):limit(20).count)
  self:assert_equal("limit", query.from(users):limit(20).kind)
  self:assert_equal(0, query.from(users):offset(0).count)
  self:assert_equal("offset", query.from(users):offset(5).kind)
  for _, bad in ipairs({ -1, 1.5, "3", math.huge }) do
    raises(self, query.InvalidExpressionError, "invalid_count", function() query.from(users):limit(bad) end)
    raises(self, query.InvalidExpressionError, "invalid_count", function() query.from(users):offset(bad) end)
  end
  raises(self, query.InvalidExpressionError, "invalid_count", function() query.from(users):limit(nil) end)
end

function T:test_distinct_wraps_its_input()
  local users = query.relation("users", { attribute_names = { "id" } })
  local q = query.from(users):projection(users.id):distinct()
  self:assert_equal("distinct", q.kind)
  self:assert_equal("projection", q.input.kind)
end

function T:test_the_specification_example_builds_the_expected_tree()
  local users = query.relation("users", { attribute_names = { "id", "email", "active", "created_at" } })
  local q = query.from(users)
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
  local users = query.relation("users", { attribute_names = { "id" } })
  local tree = query.from(users)
  local before = tostring(tree)
  local derived = {
    tree:selection(users.id:equals(1)), tree:projection(users.id), tree:ordering(users.id), tree:limit(1), tree:offset(1),
    tree:distinct(),
  }
  for _, value in ipairs(derived) do self:assert_false(rawequal(tree, value)) end
  self:assert_equal(before, tostring(tree))
  self:assert_equal("relation", tree.kind)
  local err = self:assert_error(function() (tree --[[@as table]]).name = "other" end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError))
  err = self:assert_error(function() tree.attribute_names[1] = "x" end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError))
end

function T:test_a_derived_expression_shares_nothing_mutable_with_the_next_one()
  local users = query.relation("users", { attribute_names = { "id" } })
  local base = query.from(users):selection(users.id:greater_than(1))
  local first = base:limit(1)
  local second = base:limit(2)
  self:assert_equal(1, first.count)
  self:assert_equal(2, second.count)
  self:assert_equal(base, first.input)
  self:assert_equal(base, second.input)
end

function T:test_the_same_construction_twice_gives_equal_values_and_the_same_text()
  local function build()
    local users = query.relation("users", { attribute_names = { "id", "age" } })
    return query.from(users):selection(users.age:between(1, 9)):projection(users.id):ordering(users.id:descending()):offset(6):limit(3)
  end
  self:assert_equal(tostring(build()), tostring(build()))
  self:assert_true(build() == build())
end

function T:test_selection_is_the_where_clause_and_projection_the_select_list_of_the_relational_algebra()
  -- documented correspondence (docs/glossary.md, "Relational algebra and SQL"): the node kinds are the algebra's names
  local users = query.relation("users", { attribute_names = { "id" } })
  self:assert_equal("selection", query.from(users):selection(users.id:equals(1)).kind)
  self:assert_equal("projection", query.from(users):projection(users.id).kind)
end

return core.finalise(T)
