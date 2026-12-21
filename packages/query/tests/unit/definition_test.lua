---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- The database-schema definition API: types, create_relation, constraints, alter_relation, indexes, raw (OQ-176).
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("DefinitionTest")

local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

local EXPRESSION, NAME = query.InvalidExpressionError, query.InvalidNameError
local types = query.definition.types
local define = query.definition.attribute_definition

local function users_relation()
  return query.definition.create_relation("users",
    define("id", types.big_integer, { identity = true, not_null = true }),
    define("email", types.varchar(255), { not_null = true }),
    define("age", types.integer),
    query.definition.primary_key({ "id" }),
    query.definition.unique({ "email" }, { name = "users_email_unique" }))
end

-- Types ------------------------------------------------------------------------------------------------------------------

function T:test_the_types_are_data_type_nodes_without_dialect()
  self:assert_equal("integer_type", types.integer.kind)
  self:assert_equal("small", types.small_integer.size)
  self:assert_equal("big", types.big_integer.size)
  self:assert_equal(true, types.text.is_data_type)
  self:assert_equal(false, types.timestamp.with_time_zone)
  self:assert_equal(true, types.timestamp_with_time_zone.with_time_zone)
  for _, name in ipairs({ "text", "boolean", "binary", "date", "time", "uuid", "json" }) do
    self:assert_equal(name .. "_type", types[name].kind)
  end
  self:assert_equal("decimal_type(precision=10, scale=2)", tostring(types.decimal(10, 2)))
  self:assert_equal("decimal_type(precision=10, scale=0)", tostring(types.decimal(10)))
  self:assert_equal('varchar_type(length=40)', tostring(types.varchar(40)))
  self:assert_equal("timestamp_type(with_time_zone=true)", tostring(types.timestamp_with_time_zone))
end

function T:test_decimal_and_varchar_refuse_what_is_not_well_formed_and_know_no_maximum()
  raises(self, EXPRESSION, "invalid_data_type", function() types.decimal(0, 0) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.decimal(-3, 0) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.decimal(5, 6) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.decimal(5, -1) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.decimal(5.5, 1) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.decimal() end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.varchar(0) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.varchar(-1) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.varchar(2.5) end)
  raises(self, EXPRESSION, "invalid_data_type", function() types.varchar("10") end)
  -- no maximum here: each translator enforces the limits of its database and reports them in its descriptor
  self:assert_equal(65, types.decimal(65, 30).precision)
  self:assert_equal(1000, types.decimal(1000, 1000).precision)
  self:assert_equal(4001, types.varchar(4001).length)
  self:assert_equal(1000000, types.varchar(1000000).length)
  raises(self, EXPRESSION, "invalid_data_type", function() define("a", "integer") end)
  raises(self, EXPRESSION, "invalid_data_type", function() define("a", query.null) end)
end

-- Attribute definitions --------------------------------------------------------------------------------------------------

function T:test_an_attribute_definition_holds_its_options_and_a_deterministic_text()
  local plain = define("age", types.integer)
  self:assert_equal(false, plain.not_null)
  self:assert_equal(false, plain.identity)
  self:assert_equal(nil, plain.default)
  self:assert_equal("attribute_definition(name=\"age\", type=integer_type(size=\"normal\"), not_null=false, identity=false)", tostring(plain))
  local full = define("active", types.boolean, { not_null = true, default = true })
  self:assert_equal("constant", full.default.kind)
  self:assert_equal(true, full.default.value)
  self:assert_equal("null", define("note", types.text, { default = query.null }).default.kind)
  self:assert_equal("raw", define("at", types.timestamp, { default = query.raw("CURRENT_TIMESTAMP") }).default.kind)
end

function T:test_an_attribute_definition_refuses_bad_names_defaults_options_and_identity_misuse()
  raises(self, NAME, "invalid_name", function() define("", types.integer) end)
  raises(self, NAME, "invalid_name", function() define(nil, types.integer) end)
  raises(self, EXPRESSION, "invalid_default", function() define("a", types.integer, { default = {} }) end)
  raises(self, EXPRESSION, "invalid_default", function() define("a", types.integer, { default = query.relation("t").x }) end)
  raises(self, EXPRESSION, "placeholder_in_definition", function() define("a", types.integer, { default = query.raw("?", { 1 }) }) end)
  raises(self, EXPRESSION, "unknown_option", function() define("a", types.integer, { nullable = true }) end)
  raises(self, EXPRESSION, "invalid_operand", function() define("a", types.integer, { not_null = "yes" }) end)
  raises(self, EXPRESSION, "identity_misuse", function() define("a", types.text, { identity = true }) end)
  raises(self, EXPRESSION, "identity_misuse", function() define("a", types.integer, { identity = true, default = 1 }) end)
  raises(self, EXPRESSION, "non_finite_number", function() define("a", types.integer, { default = 1 / 0 }) end)
end

-- create_relation --------------------------------------------------------------------------------------------------------

function T:test_create_relation_holds_attributes_and_constraints_in_order()
  local create = users_relation()
  self:assert_equal("create_relation", create.kind)
  self:assert_equal("users", create.name)
  self:assert_equal(nil, create.database_schema)
  self:assert_equal(3, #create.attributes)
  self:assert_equal("email", create.attributes[2].name)
  self:assert_equal(2, #create.constraints)
  self:assert_equal("primary_key", create.constraints[1].kind)
  self:assert_equal("users_email_unique", create.constraints[2].constraint_name)
  self:assert_equal(
    'create_relation(name="users", attributes=[attribute_definition(name="id", type=integer_type(size="big"), not_null=true, identity=true), '
      .. 'attribute_definition(name="email", type=varchar_type(length=255), not_null=true, identity=false), '
      .. 'attribute_definition(name="age", type=integer_type(size="normal"), not_null=false, identity=false)], '
      .. 'constraints=[primary_key(attribute_names=["id"]), unique(constraint_name="users_email_unique", attribute_names=["email"])])',
    tostring(create))
end

function T:test_a_relation_node_gives_its_database_schema_and_is_equal_to_a_name_otherwise()
  local relation = query.relation("users", { database_schema = "app" })
  local create = query.definition.create_relation(relation, define("id", types.integer))
  self:assert_equal("app", create.database_schema)
  self:assert_equal("users", create.name)
  raises(self, EXPRESSION, "aliased_target", function() query.definition.create_relation(query.relation("users", { alias = "u" }), define("id", types.integer)) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.definition.create_relation(query.from(relation):selection(true), define("id", types.integer)) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.definition.create_relation(nil, define("id", types.integer)) end)
  raises(self, NAME, "invalid_name", function() query.definition.create_relation("", define("id", types.integer)) end)
end

function T:test_create_relation_refuses_no_attribute_duplicates_and_foreign_parts()
  raises(self, EXPRESSION, "empty_list", function() query.definition.create_relation("t") end)
  raises(self, EXPRESSION, "empty_list", function() query.definition.create_relation("t", query.definition.primary_key({ "id" })) end)
  raises(self, NAME, "duplicate_name", function()
    query.definition.create_relation("t", define("id", types.integer), define("id", types.text))
  end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_relation("t", define("id", types.integer), "id") end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_relation("t", define("id", types.integer), types.text) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_relation("t", define("id", types.integer), query.definition.drop_attribute("id")) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_relation("t", query.relation("x")) end)
end

function T:test_constraints_name_only_defined_attributes_and_have_distinct_names()
  local id = define("id", types.integer)
  raises(self, NAME, "unknown_attribute", function() query.definition.create_relation("t", id, query.definition.primary_key({ "nope" })) end)
  raises(self, NAME, "unknown_attribute", function() query.definition.create_relation("t", id, query.definition.unique({ "id", "nope" })) end)
  raises(self, NAME, "unknown_attribute", function() query.definition.create_relation("t", id, query.definition.foreign_key({ "nope" }, "u", { "id" })) end)
  raises(self, EXPRESSION, "multiple_primary_keys", function()
    query.definition.create_relation("t", id, define("b", types.integer), query.definition.primary_key({ "id" }), query.definition.primary_key({ "b" }))
  end)
  raises(self, NAME, "duplicate_name", function()
    query.definition.create_relation("t", id, query.definition.unique({ "id" }, { name = "c" }), query.definition.check(query.relation("t").id:greater_than(0), { name = "c" }))
  end)
end

function T:test_primary_key_and_unique_refuse_empty_duplicate_and_bad_names()
  raises(self, EXPRESSION, "empty_list", function() query.definition.primary_key({}) end)
  raises(self, NAME, "duplicate_name", function() query.definition.primary_key({ "a", "a" }) end)
  raises(self, NAME, "invalid_name", function() query.definition.unique({ "a", "" }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.unique("a") end)
  raises(self, NAME, "invalid_name", function() query.definition.unique({ "a" }, { name = "" }) end)
  raises(self, EXPRESSION, "unknown_option", function() query.definition.unique({ "a" }, { called = "x" }) end)
end

function T:test_foreign_key_has_references_and_defaults_its_actions()
  local key = query.definition.foreign_key({ "user_id" }, query.relation("users", { database_schema = "app" }), { "id" })
  self:assert_equal("foreign_key", key.kind)
  self:assert_equal("users", key.referenced_name)
  self:assert_equal("app", key.referenced_database_schema)
  self:assert_equal("no_action", key.on_delete)
  self:assert_equal("no_action", key.on_update)
  local cascade = query.definition.foreign_key({ "user_id" }, "users", { "id" }, { on_delete = "cascade", on_update = "restrict", name = "fk" })
  self:assert_equal("cascade", cascade.on_delete)
  self:assert_equal("restrict", cascade.on_update)
  self:assert_equal(
    'foreign_key(constraint_name="fk", attribute_names=["user_id"], referenced_name="users", referenced_attribute_names=["id"], on_delete="cascade", on_update="restrict")',
    tostring(cascade))
  for _, action in ipairs({ "no_action", "restrict", "cascade", "set_null", "set_default" }) do
    self:assert_equal(action, query.definition.foreign_key({ "a" }, "u", { "b" }, { on_update = action }).on_update)
  end
end

function T:test_foreign_key_refuses_arity_actions_and_targets()
  raises(self, EXPRESSION, "arity_mismatch", function() query.definition.foreign_key({ "a", "b" }, "u", { "id" }) end)
  raises(self, EXPRESSION, "invalid_action", function() query.definition.foreign_key({ "a" }, "u", { "id" }, { on_delete = "delete" }) end)
  raises(self, EXPRESSION, "invalid_action", function() query.definition.foreign_key({ "a" }, "u", { "id" }, { on_update = 1 }) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.definition.foreign_key({ "a" }, nil, { "id" }) end)
  raises(self, EXPRESSION, "aliased_target", function() query.definition.foreign_key({ "a" }, query.relation("u", { alias = "x" }), { "id" }) end)
end

function T:test_set_null_needs_a_nullable_attribute()
  local key = query.definition.foreign_key({ "user_id" }, "users", { "id" }, { on_delete = "set_null" })
  query.definition.create_relation("orders", define("user_id", types.integer), key)
  raises(self, EXPRESSION, "invalid_action", function()
    query.definition.create_relation("orders", define("user_id", types.integer, { not_null = true }), key)
  end)
end

function T:test_check_holds_a_predicate_whose_literals_are_constants()
  local users = query.relation("users")
  local check = query.definition.check(users.age:greater_than_or_equal(18), { name = "adult" })
  self:assert_equal("check", check.kind)
  self:assert_equal("adult", check.constraint_name)
  self:assert_equal("comparison", check.predicate.kind)
  local create = query.definition.create_relation("users", define("age", types.integer), check)
  self:assert_equal(check, create.constraints[1])
end

function T:test_check_refuses_aggregates_sub_queries_placeholders_and_non_predicates()
  local users = query.relation("users")
  local age = users.age
  raises(self, EXPRESSION, "aggregate_misplaced", function() query.definition.check(query.count(age):greater_than(1)) end)
  raises(self, EXPRESSION, "subquery_in_definition", function() query.definition.check(query.from(users):exists()) end)
  raises(self, EXPRESSION, "subquery_in_definition", function() query.definition.check(age:in_query(query.from(users):projection(age))) end)
  raises(self, EXPRESSION, "subquery_in_definition", function() query.definition.check(age:equals(query.from(users):projection(age):scalar())) end)
  raises(self, EXPRESSION, "placeholder_in_definition", function() query.definition.check(query.raw("age > ?", { 1 })) end)
  raises(self, EXPRESSION, "not_a_predicate", function() query.definition.check(age:plus(1)) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.check(users) end)
  raises(self, EXPRESSION, "missing_operand", function() query.definition.check(nil) end)
  query.definition.check(query.raw("age > 0"))
end

function T:test_a_check_reads_only_the_defined_attributes_of_its_relation()
  local age = define("age", types.integer)
  raises(self, EXPRESSION, "unknown_qualifier", function()
    query.definition.create_relation("users", age, query.definition.check(query.relation("other").age:greater_than(0)))
  end)
  raises(self, NAME, "unknown_attribute", function()
    query.definition.create_relation("users", age, query.definition.check(query.relation("users").height:greater_than(0)))
  end)
  raises(self, EXPRESSION, "unknown_qualifier", function()
    query.definition.create_relation("users", age, query.definition.check(query.relation("users", { alias = "u" }).age:greater_than(0)))
  end)
end

-- drop_relation, rename_relation -----------------------------------------------------------------------------------------

function T:test_drop_relation_and_rename_relation()
  local drop = query.definition.drop_relation("users")
  self:assert_equal('drop_relation(name="users", if_exists=false)', tostring(drop))
  self:assert_equal(true, query.definition.drop_relation("users", { if_exists = true }).if_exists)
  self:assert_equal("app", query.definition.drop_relation(query.relation("users", { database_schema = "app" })).database_schema)
  self:assert_equal('rename_relation(name="users", new_name="people")', tostring(query.definition.rename_relation("users", "people")))
  raises(self, NAME, "same_name", function() query.definition.rename_relation("users", "users") end)
  raises(self, NAME, "invalid_name", function() query.definition.rename_relation("users", "") end)
  raises(self, EXPRESSION, "unknown_option", function() query.definition.drop_relation("users", { cascade = true }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.drop_relation("users", { if_exists = 1 }) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.definition.drop_relation(1) end)
  raises(self, EXPRESSION, "aliased_target", function() query.definition.rename_relation(query.relation("users", { alias = "u" }), "people") end)
end

-- alter_relation ---------------------------------------------------------------------------------------------------------

function T:test_alter_relation_holds_its_alterations_in_order()
  local alter = query.definition.alter_relation("users",
    query.definition.add_attribute(define("nickname", types.varchar(40))),
    query.definition.rename_attribute("nickname", "alias"),
    query.definition.alter_attribute("alias", { type = types.text, not_null = true, default = "none" }),
    query.definition.drop_attribute("age"))
  self:assert_equal("alter_relation", alter.kind)
  self:assert_equal(4, #alter.alterations)
  self:assert_equal("add_attribute", alter.alterations[1].kind)
  self:assert_equal("nickname", alter.alterations[1].attribute.name)
  self:assert_equal("alias", alter.alterations[2].new_name)
  local change = alter.alterations[3]
  self:assert_equal("text_type", change.type.kind)
  self:assert_equal(true, change.not_null)
  self:assert_equal("none", change.default.value)
  self:assert_equal(false, change.drop_default)
  self:assert_equal("age", alter.alterations[4].name)
  self:assert_equal('alter_attribute(name="alias", type=text_type(), not_null=true, default=constant(value="none"), drop_default=false)',
    change:describe({ values = true }))
end

function T:test_alter_attribute_leaves_what_it_does_not_say_and_can_allow_null_or_drop_the_default()
  local allow = query.definition.alter_attribute("a", { not_null = false })
  self:assert_equal(false, allow.not_null)
  self:assert_equal(nil, allow.type)
  self:assert_equal(true, query.definition.alter_attribute("a", { drop_default = true }).drop_default)
  self:assert_equal("null", query.definition.alter_attribute("a", { default = query.null }).default.kind)
end

function T:test_alterations_refuse_empty_conflicting_and_foreign_arguments()
  raises(self, EXPRESSION, "empty_list", function() query.definition.alter_attribute("a", {}) end)
  raises(self, EXPRESSION, "empty_list", function() query.definition.alter_attribute("a") end)
  raises(self, EXPRESSION, "conflicting_options", function() query.definition.alter_attribute("a", { default = 1, drop_default = true }) end)
  raises(self, EXPRESSION, "unknown_option", function() query.definition.alter_attribute("a", { identity = true }) end)
  raises(self, EXPRESSION, "invalid_data_type", function() query.definition.alter_attribute("a", { type = "text" }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.alter_attribute("a", { not_null = 1 }) end)
  raises(self, NAME, "same_name", function() query.definition.rename_attribute("a", "a") end)
  raises(self, NAME, "invalid_name", function() query.definition.drop_attribute("") end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.add_attribute("a") end)
  raises(self, EXPRESSION, "empty_list", function() query.definition.alter_relation("users") end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.alter_relation("users", define("a", types.integer)) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.alter_relation("users", query.definition.primary_key({ "a" })) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.alter_relation("users", "drop") end)
end

function T:test_add_constraint_and_drop_constraint_are_alterations()
  local add = query.definition.add_constraint(query.definition.unique({ "email" }, { name = "users_email_unique" }))
  self:assert_equal("add_constraint", add.kind)
  self:assert_equal("unique", add.constraint.kind)
  self:assert_equal(true, add.is_alteration)
  local drop = query.definition.drop_constraint("users_email_unique")
  self:assert_equal("drop_constraint", drop.kind)
  self:assert_equal("users_email_unique", drop.name)
  local alter = query.definition.alter_relation("users", add, drop,
    query.definition.add_constraint(query.definition.foreign_key({ "team_id" }, "teams", { "id" }, { on_delete = "cascade" })),
    query.definition.add_constraint(query.definition.check(query.relation("users").age:greater_than(0), { name = "adult" })))
  self:assert_equal(4, #alter.alterations)
  self:assert_equal("add_constraint", alter.alterations[1].kind)
  self:assert_equal("drop_constraint", alter.alterations[2].kind)
  self:assert_equal(
    'add_constraint(constraint=unique(constraint_name="users_email_unique", attribute_names=["email"]))', tostring(add))
  self:assert_equal('drop_constraint(name="users_email_unique")', tostring(drop))
  -- every constraint of a node tree is reached by the walk
  local kinds = {}
  for _, child in ipairs(alter:children()) do kinds[#kinds + 1] = child.kind end
  self:assert_equal("add_constraint,drop_constraint,add_constraint,add_constraint", table.concat(kinds, ","))
end

function T:test_add_constraint_and_drop_constraint_validate_like_create_relation()
  local pk = query.definition.primary_key({ "id" })
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.add_constraint("unique") end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.add_constraint(nil) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.add_constraint(define("a", types.integer)) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.add_constraint(query.definition.drop_constraint("c")) end)
  raises(self, NAME, "invalid_name", function() query.definition.drop_constraint("") end)
  raises(self, NAME, "invalid_name", function() query.definition.drop_constraint(nil) end)
  raises(self, NAME, "invalid_name", function() query.definition.drop_constraint("a\0b") end)
  -- one primary key, distinct constraint names, a check that reads only its relation
  raises(self, EXPRESSION, "multiple_primary_keys", function()
    query.definition.alter_relation("users", query.definition.add_constraint(pk), query.definition.add_constraint(pk))
  end)
  raises(self, NAME, "duplicate_name", function()
    query.definition.alter_relation("users",
      query.definition.add_constraint(query.definition.unique({ "a" }, { name = "c" })),
      query.definition.add_constraint(query.definition.unique({ "b" }, { name = "c" })))
  end)
  raises(self, EXPRESSION, "unknown_qualifier", function()
    query.definition.alter_relation("users", query.definition.add_constraint(query.definition.check(query.relation("other").age:greater_than(0))))
  end)
  -- the attributes of the relation are not known to alter_relation: the database checks the names a constraint gives
  self:assert_equal(1, #query.definition.alter_relation("users", query.definition.add_constraint(query.definition.unique({ "anything" }))).alterations)
  -- a constraint is not an alteration of its own
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.alter_relation("users", pk) end)
end

-- Indexes ----------------------------------------------------------------------------------------------------------------

function T:test_create_index_holds_ordered_keys_and_options()
  local users = query.relation("users", { attribute_names = { "email", "age" } })
  local index = query.definition.create_index("users_by_age", users, { "email", users.age:descending() }, { unique = true })
  self:assert_equal("create_index", index.kind)
  self:assert_equal("users", index.relation_name)
  self:assert_equal(true, index.unique)
  self:assert_equal(nil, index.if_not_exists)
  self:assert_equal("ascending", index.keys[1].direction)
  self:assert_equal("age", index.keys[2].name)
  self:assert_equal("descending", index.keys[2].direction)
  self:assert_equal(
    'create_index(name="users_by_age", relation_name="users", keys=[index_key(name="email", direction="ascending"), '
      .. 'index_key(name="age", direction="descending")], unique=true)',
    tostring(index))
  local plain = query.definition.create_index("i", "users", { users.email:ascending() })
  self:assert_equal(false, plain.unique)
  -- an index is created, not "created if absent": the option is gone (drop_index keeps if_exists)
  local err = raises(self, EXPRESSION, "unknown_option", function()
    query.definition.create_index("i", "users", { "email" }, { if_not_exists = true })
  end)
  self:assert_equal('"if_not_exists"', err.context.option) -- shown, quoted: the option is a caller's string
  self:assert_equal(true, query.definition.drop_index("i", "users", { if_exists = true }).if_exists)
  self:assert_equal(true, query.definition.drop_relation("users", { if_exists = true }).if_exists)
end

function T:test_create_index_refuses_empty_duplicate_and_foreign_keys()
  local users = query.relation("users", { attribute_names = { "email", "age" } })
  local orders = query.relation("orders", { attribute_names = { "id" } })
  raises(self, EXPRESSION, "empty_list", function() query.definition.create_index("i", users, {}) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_index("i", users, "email") end)
  raises(self, NAME, "duplicate_name", function() query.definition.create_index("i", users, { "email", users.email:descending() }) end)
  raises(self, EXPRESSION, "unknown_qualifier", function() query.definition.create_index("i", users, { orders.id:ascending() }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_index("i", users, { users.age:plus(1):ascending() }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_index("i", users, { users.age:ascending("first") }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_index("i", users, { users.age }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.definition.create_index("i", users, { 1 }) end)
  raises(self, NAME, "invalid_name", function() query.definition.create_index("", users, { "email" }) end)
  raises(self, EXPRESSION, "unknown_option", function() query.definition.create_index("i", users, { "email" }, { partial = true }) end)
  raises(self, EXPRESSION, "not_a_relation", function() query.definition.create_index("i", nil, { "email" }) end)
end

function T:test_drop_index_names_its_relation()
  local drop = query.definition.drop_index("users_by_age", query.relation("users", { database_schema = "app" }), { if_exists = true })
  self:assert_equal("drop_index", drop.kind)
  self:assert_equal("users", drop.relation_name)
  self:assert_equal("app", drop.database_schema)
  self:assert_equal(true, drop.if_exists)
  self:assert_equal('drop_index(name="i", relation_name="users", if_exists=false)', tostring(query.definition.drop_index("i", "users")))
  raises(self, NAME, "invalid_name", function() query.definition.drop_index("", "users") end)
  raises(self, EXPRESSION, "not_a_relation", function() query.definition.drop_index("i") end)
end

-- Raw --------------------------------------------------------------------------------------------------------------------

function T:test_raw_definition_is_text_only()
  local raw = query.definition.raw_definition("CREATE EXTENSION IF NOT EXISTS citext -- why? ")
  self:assert_equal("raw_definition", raw.kind)
  self:assert_equal(0, #raw:children())
  self:assert_equal('raw_definition(text="CREATE EXTENSION IF NOT EXISTS citext -- why? ")', tostring(raw))
  raises(self, EXPRESSION, "invalid_text", function() query.definition.raw_definition("") end)
  raises(self, EXPRESSION, "invalid_text", function() query.definition.raw_definition("a\0b") end)
  raises(self, EXPRESSION, "invalid_text", function() query.definition.raw_definition(nil) end)
  raises(self, EXPRESSION, "invalid_text", function() query.definition.raw_definition({}) end)
end

-- Node contract and statement-likeness -----------------------------------------------------------------------------------

function T:test_a_definition_is_a_statement_that_is_not_a_query()
  local create = users_relation()
  self:assert_equal(true, create.is_definition)
  self:assert_equal(true, create.is_statement)
  self:assert_equal(nil, create.is_query)
  self:assert_true(core.is_instance_of(create, query.Statement))
  self:assert_true(core.is_instance_of(create, query.DefinitionStatement))
  self:assert_true(core.is_instance_of(types.text, query.DataType))
  local users = query.relation("users", { attribute_names = { "id" } })
  for _, definition in ipairs({ create, query.definition.drop_relation("users"), query.definition.rename_relation("users", "p"),
    query.definition.alter_relation("users", query.definition.drop_attribute("a")), query.definition.create_index("i", "users", { "id" }),
    query.definition.drop_index("i", "users"), query.definition.raw_definition("x") }) do
    raises(self, EXPRESSION, "not_a_query", function() query.from(users):join(definition, true) end)
    raises(self, EXPRESSION, "not_a_query", function() query.from(users):union(definition) end)
    raises(self, EXPRESSION, "not_a_query", function() users.id:in_query(definition) end)
    raises(self, EXPRESSION, "not_a_query", function() query.relation(definition, { alias = "d" }) end)
    raises(self, EXPRESSION, "not_a_query", function() query.common_table("c", definition) end)
    raises(self, EXPRESSION, "not_a_query", function() query.insert(users, { "id" }):from(definition) end)
    raises(self, EXPRESSION, "not_a_relation", function() query.delete(definition) end)
  end
end

function T:test_nodes_follow_the_contract_children_in_walk_order_and_accept()
  local create = users_relation()
  self:assert_equal("create_relation", create.kind)
  self:assert_equal("name", create.field_names[1])
  local children = create:children()
  self:assert_equal(5, #children)
  self:assert_equal("attribute_definition", children[1].kind)
  self:assert_equal("primary_key", children[4].kind)
  local check = query.definition.create_relation("t", define("a", types.integer, { default = 5 }),
    query.definition.check(query.relation("t").a:between(1, 9)))
  local kinds = {}
  local function visit(found)
    kinds[#kinds + 1] = found.kind
    for _, child in ipairs(found:children()) do visit(child) end
  end
  visit(check)
  self:assert_equal("create_relation,attribute_definition,integer_type,constant,check,between,attribute,constant,constant",
    table.concat(kinds, ","))
  local seen = {}
  local result = create:accept({ create_relation = function(_, found) seen[#seen + 1] = found.kind; return "created" end })
  self:assert_equal("created", result)
  raises(self, query.UnsupportedNodeError, nil, function() create:accept({}) end)
end

function T:test_the_definition_builders_live_under_query_definition_only()
  for _, name in ipairs({ "create_relation", "drop_relation", "rename_relation", "alter_relation", "add_attribute", "drop_attribute",
    "rename_attribute", "alter_attribute", "add_constraint", "drop_constraint", "create_index", "drop_index", "raw_definition",
    "attribute_definition", "primary_key", "unique", "foreign_key", "check" }) do
    self:assert_equal("function", type(query.definition[name]), name)
    self:assert_equal(nil, query[name], name)
  end
  self:assert_equal(nil, query.types)
  self:assert_true(query.definition.types == types)
  self:assert_equal("integer_type", query.definition.types.integer.kind)
end

function T:test_a_definition_binds_nothing_and_knows_no_limit_of_a_database()
  local create = query.definition.create_relation("t", define("price", types.decimal(60, 30), { default = 1.5 }),
    define("name", types.varchar(100000), { default = "x" }))
  for _, found in ipairs({ create }) do
    local function visit(current)
      self:assert_true(current.kind ~= "parameter", "a definition holds no parameter")
      for _, child in ipairs(current:children()) do visit(child) end
    end
    visit(found)
  end
  self:assert_equal(60, create.attributes[1].type.precision)
  self:assert_equal(100000, create.attributes[2].type.length)
end

function T:test_a_definition_is_immutable()
  local create = users_relation()
  for _, write in ipairs({
    function() create.name = "other" end,
    function() create.attributes[1] = nil end,
    function() types.integer.size = "big" end,
    function() create.constraints[1].attribute_names[1] = "x" end,
  }) do
    self:assert_true(core.is_instance_of(self:assert_error(write), core.ConformanceError))
  end
end

return core.finalise(T)
