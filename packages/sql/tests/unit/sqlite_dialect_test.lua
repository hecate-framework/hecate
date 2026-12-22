---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- Golden SQL of the SQLite translator.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local T = test.Case("SqlSqliteDialectTest")

local descriptor = { dialect = "sqlite", version = "3.45.1" }

local function translate(expression, given)
  local statements = sql.dialect.translate(given or descriptor, expression)
  return statements[1].text, statements[1].parameters, statements
end

local function raises(case, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, sql.TranslationError), tostring(err))
  case:assert_equal(reason, err.context.reason)
  case:assert_equal("sqlite", err.context.dialect)
end

local users = query.relation("users", { attribute_names = { "id", "email", "age", "active" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

function T:test_numbered_placeholders_follow_the_walk_and_a_shared_node_is_one_parameter()
  local q = query.from(users):selection(users.age:greater_than(18)):projection(users.age:plus(5):rename("later"))
    :ordering(users.id:descending("last")):offset(5):limit(20)
  local text, parameters = translate(q)
  self:assert_equal('SELECT "users"."age" + ?2 AS "later" FROM "users" WHERE "users"."age" > ?1 '
    .. 'ORDER BY "users"."id" DESC NULLS LAST LIMIT 20 OFFSET 5', text)
  self:assert_equal({ 18, 5 }, parameters)
  local p = query.parameter("x")
  text, parameters = translate(query.from(users):selection(query.disjunction(users.email:equals(p), users.id:equals(p))))
  self:assert_equal('SELECT * FROM "users" WHERE "users"."email" = ?1 OR "users"."id" = ?1', text)
  self:assert_equal({ "x" }, parameters)
end

function T:test_an_offset_without_a_limit_uses_a_negative_limit()
  self:assert_equal('SELECT * FROM "users" LIMIT -1 OFFSET 3', (translate(query.from(users):offset(3))))
end

function T:test_joins_depend_on_the_version()
  local on = users.id:equals(orders.user_id)
  self:assert_equal('SELECT * FROM "users" LEFT JOIN "orders" ON "users"."id" = "orders"."user_id"',
    (translate(query.from(users):left_join(orders, on))))
  self:assert_equal('SELECT * FROM "users" FULL JOIN "orders" ON "users"."id" = "orders"."user_id"',
    (translate(query.from(users):full_join(orders, on))))
  raises(self, "unsupported_feature", function() return translate(query.from(users):full_join(orders, on), { dialect = "sqlite", version = "3.38.0" }) end)
  raises(self, "unsupported_feature", function() return translate(query.from(users):right_join(orders, on), { dialect = "sqlite" }) end)
end

function T:test_a_compound_select_has_bare_members_from_left_to_right()
  local ids, other = query.from(users):projection(users.id), query.from(orders):projection(orders.user_id)
  self:assert_equal('SELECT "users"."id" FROM "users" UNION ALL SELECT "orders"."user_id" FROM "orders"',
    (translate(ids:union_all(other))))
  self:assert_equal('SELECT "users"."id" FROM "users" UNION SELECT "orders"."user_id" FROM "orders" '
    .. 'EXCEPT SELECT "orders"."id" FROM "orders" LIMIT 3',
    (translate(ids:union(other):difference(query.from(orders):projection(orders.id)):limit(3))))
  raises(self, "unsupported_feature", function() return translate(ids:intersection_all(other)) end)
  raises(self, "unsupported_shape", function() return translate(ids:union(other:intersection(ids))) end)
  raises(self, "unsupported_shape", function() return translate(ids:ordering(users.id:ascending()):union(other)) end)
  raises(self, "unsupported_shape", function() return translate(ids:limit(1):union(other)) end)
end

function T:test_nulls_ordering_is_native()
  self:assert_equal('SELECT * FROM "users" ORDER BY "users"."age" ASC NULLS LAST', (translate(query.from(users):ordering(users.age:ascending("last")))))
end

-- RETURNING and DEFAULT ------------------------------------------------------------------------------------------------

function T:test_returning_from_3_35()
  local insert = query.insert(users, { "email" }):values({ "a@x" }):returning(users.id)
  self:assert_equal('INSERT INTO "users" ("email") VALUES (?1) RETURNING "users"."id"', (translate(insert)))
  local update = query.update(users, { active = false }):where(users.id:equals(1)):returning(users.id)
  self:assert_equal('UPDATE "users" SET "active" = ?1 WHERE "users"."id" = ?2 RETURNING "users"."id"', (translate(update)))
  self:assert_equal('DELETE FROM "users" WHERE "users"."id" = ?1 RETURNING "users"."id"',
    (translate(query.delete(users):where(users.id:equals(1)):returning(users.id))))
  raises(self, "unsupported_capability", function() return translate(insert, { dialect = "sqlite", version = "3.34.1" }) end)
  raises(self, "unsupported_capability", function() return translate(insert, { dialect = "sqlite" }) end)
  raises(self, "unsupported_capability", function()
    return translate(insert, { dialect = "sqlite", version = "3.45.1", capabilities = { returning = false } })
  end)
  self:assert_equal('INSERT INTO "users" ("email") VALUES (?1) RETURNING "users"."id"',
    (translate(insert, { dialect = "sqlite", capabilities = { returning = true } })))
end

function T:test_default_in_values_is_refused()
  raises(self, "unsupported_feature", function() return translate(query.insert(users, { "email" }):values({ query.default })) end)
  self:assert_equal('INSERT INTO "users" ("email", "active") VALUES (NULL, ?1)',
    (translate(query.insert(users, { "email", "active" }):values({ query.null, true }))))
end

-- Definitions ----------------------------------------------------------------------------------------------------------

function T:test_an_identity_is_an_integer_primary_key_autoincrement()
  local t = query.definition.types
  local q = query.definition.create_relation("accounts",
    query.definition.attribute_definition("id", t.big_integer, { identity = true, not_null = true }),
    query.definition.attribute_definition("name", t.varchar(80), { not_null = true, default = "anon" }),
    query.definition.attribute_definition("balance", t.decimal(12, 2), { default = 0 }),
    query.definition.attribute_definition("active", t.boolean, { default = true }),
    query.definition.attribute_definition("born", t.date),
    query.definition.attribute_definition("seen", t.timestamp_with_time_zone),
    query.definition.attribute_definition("owner_id", t.uuid),
    query.definition.attribute_definition("doc", t.json),
    query.definition.attribute_definition("blob", t.binary),
    query.definition.primary_key({ "id" }, { name = "pk_accounts" }),
    query.definition.unique({ "name" }),
    query.definition.foreign_key({ "owner_id" }, "owners", { "id" }, { on_delete = "set_default" }))
  self:assert_equal('CREATE TABLE "accounts" ("id" INTEGER CONSTRAINT "pk_accounts" PRIMARY KEY AUTOINCREMENT NOT NULL, '
    .. "\"name\" VARCHAR(80) NOT NULL DEFAULT 'anon', \"balance\" NUMERIC(12, 2) DEFAULT 0, \"active\" BOOLEAN DEFAULT 1, "
    .. '"born" DATE, "seen" TIMESTAMP, "owner_id" CHAR(36), "doc" TEXT, "blob" BLOB, UNIQUE ("name"), '
    .. 'FOREIGN KEY ("owner_id") REFERENCES "owners" ("id") ON DELETE SET DEFAULT ON UPDATE NO ACTION)', (translate(q)))
end

function T:test_an_identity_needs_to_be_the_one_integer_primary_key()
  local t = query.definition.types
  raises(self, "unsupported_shape", function()
    return translate(query.definition.create_relation("a", query.definition.attribute_definition("id", t.integer, { identity = true })))
  end)
  raises(self, "unsupported_shape", function()
    return translate(query.definition.create_relation("a", query.definition.attribute_definition("id", t.integer, { identity = true }),
      query.definition.attribute_definition("n", t.integer), query.definition.primary_key({ "id", "n" })))
  end)
  raises(self, "unsupported_feature", function()
    return translate(query.definition.create_relation("a", query.definition.attribute_definition("id", t.integer), query.definition.attribute_definition("n", t.integer),
      query.definition.foreign_key({ "n" }, query.relation("o", { database_schema = "other", attribute_names = { "id" } }), { "id" })))
  end)
end

function T:test_the_schema_qualifies_the_index_not_the_table()
  local indexed = query.relation("users", { database_schema = "app", attribute_names = { "email" } })
  self:assert_equal('CREATE UNIQUE INDEX "app"."ix" ON "users" ("email")',
    (translate(query.definition.create_index("ix", indexed, { "email" }, { unique = true }))))
  self:assert_equal('DROP INDEX IF EXISTS "ix"', (translate(query.definition.drop_index("ix", "users", { if_exists = true }))))
  self:assert_equal('DROP TABLE "users"', (translate(query.definition.drop_relation("users"))))
  self:assert_equal('ALTER TABLE "users" RENAME TO "people"', (translate(query.definition.rename_relation("users", "people"))))
end

function T:test_alter_relation_keeps_what_sqlite_has()
  local t = query.definition.types
  local q = query.definition.alter_relation("users", query.definition.add_attribute(query.definition.attribute_definition("nick", t.text, { default = "n" })),
    query.definition.drop_attribute("age"), query.definition.rename_attribute("email", "mail"))
  local _, _, statements = translate(q)
  local texts = {}
  for index, statement in ipairs(statements) do texts[index] = statement.text end
  self:assert_equal({
    "ALTER TABLE \"users\" ADD COLUMN \"nick\" TEXT DEFAULT 'n'",
    'ALTER TABLE "users" DROP COLUMN "age"',
    'ALTER TABLE "users" RENAME COLUMN "email" TO "mail"',
  }, texts)
  raises(self, "unsupported_feature", function()
    return translate(query.definition.alter_relation("users", query.definition.alter_attribute("active", { not_null = true })))
  end)
  raises(self, "unsupported_feature", function()
    return translate(query.definition.alter_relation("users", query.definition.add_attribute(query.definition.attribute_definition("id", t.integer, { identity = true }))))
  end)
end

-- Hostile input ----------------------------------------------------------------------------------------------------------

function T:test_hostile_names_are_quoted_with_the_quote_doubled()
  local hostile = 'x"; DROP TABLE users; --'
  local doubled = '"x""; DROP TABLE users; --"'
  local relation = query.relation(hostile, { database_schema = hostile, alias = hostile, attribute_names = { hostile } })
  local select = query.from(relation):selection(relation[hostile]:equals(1)):projection(relation[hostile]:rename(hostile))
  self:assert_equal(("SELECT %s.%s AS %s FROM %s.%s AS %s WHERE %s.%s = ?1"):format(doubled, doubled, doubled, doubled, doubled,
    doubled, doubled, doubled), (translate(select)))
  local target = query.relation(hostile, { database_schema = hostile, attribute_names = { hostile } })
  self:assert_equal(("CREATE TABLE %s.%s (%s TEXT, CONSTRAINT %s UNIQUE (%s))"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.definition.create_relation(target, query.definition.attribute_definition(hostile, query.definition.types.text),
      query.definition.unique({ hostile }, { name = hostile })))))
  self:assert_equal(("CREATE INDEX %s.%s ON %s (%s)"):format(doubled, doubled, doubled, doubled),
    (translate(query.definition.create_index(hostile, target, { hostile }))))
  self:assert_equal(("CREATE TABLE %s (%s INTEGER CONSTRAINT %s PRIMARY KEY AUTOINCREMENT)"):format(doubled, doubled, doubled),
    (translate(query.definition.create_relation(hostile, query.definition.attribute_definition(hostile, query.definition.types.integer, { identity = true }),
      query.definition.primary_key({ hostile }, { name = hostile })))))
end

function T:test_a_hostile_value_is_never_written_into_a_query()
  local hostile = "x'; DROP TABLE users; --"
  local text, parameters = translate(query.from(users):selection(users.email:equals(hostile)))
  self:assert_equal('SELECT * FROM "users" WHERE "users"."email" = ?1', text)
  self:assert_equal({ hostile }, parameters)
  self:assert_true(not text:find("DROP", 1, true))
end

function T:test_hostile_string_constants_double_the_quote_and_keep_the_backslash()
  local function default(value)
    local text = translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.text, { default = value })))
    return text
  end
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT 'it''s')]], default("it's"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT '''; DROP TABLE t; --')]], default("'; DROP TABLE t; --"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT '\''; DROP TABLE t; --')]], default("\\'; DROP TABLE t; --"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT 'a\b')]], default("a\\b"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT (-5))]], default(-5))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT 0)]], default(false))
end

function T:test_a_connection_translates_with_the_dialect_of_its_descriptor()
  local connection = sql.FakeDriver({ dialect = "sqlite" }):connect("x")
  connection:query(query.from(users):selection(users.email:equals("a'b")):projection(users.id))
  self:assert_equal('SELECT "users"."id" FROM "users" WHERE "users"."email" = ?1', connection.statements[1].text)
  self:assert_equal({ "a'b" }, connection.statements[1].parameters)
end

return core.finalise(T)
