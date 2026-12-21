---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- Golden SQL of the PostgreSQL translator, and `connection:execute(expression)`.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local from = query.from
local sql = require("hecate.sql")
local T = test.Case("SqlPostgreSqlDialectTest")

local descriptor = { dialect = "postgresql" }

--- Translates and returns the text and the parameters of the (only) statement.
local function translate(expression)
  local statements = sql.dialect.translate(descriptor, expression)
  return statements[1].text, statements[1].parameters, statements
end

local function raises(case, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, sql.TranslationError), tostring(err))
  case:assert_equal(reason, err.context.reason)
end

--- `statement:check()` refuses an incomplete statement first (`incomplete_statement`, `context.missing`).
local function incomplete(case, missing, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, query.InvalidExpressionError), tostring(err))
  case:assert_equal("incomplete_statement", err.context.reason)
  case:assert_equal(missing, err.context.missing)
end

local users = query.relation("users", { attribute_names = { "id", "email", "age", "active" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

-- Queries --------------------------------------------------------------------------------------------------------------

function T:test_a_relation_alone_selects_every_attribute()
  self:assert_equal('SELECT * FROM "users"', (translate(from(users))))
  self:assert_equal('SELECT * FROM "app"."users" AS "u"',
    (translate(from(query.relation("users", { database_schema = "app", alias = "u" })))))
end

function T:test_selection_projection_ordering_limit_and_offset_are_one_select()
  local q = from(users):selection(users.active:equals(true)):projection(users.id, users.email:rename("mail"))
    :ordering(users.id:descending("last")):offset(5):limit(20)
  local text, parameters = translate(q)
  self:assert_equal('SELECT "users"."id", "users"."email" AS "mail" FROM "users" WHERE "users"."active" = $1 '
    .. 'ORDER BY "users"."id" DESC NULLS LAST LIMIT 20 OFFSET 5', text)
  self:assert_equal(1, #parameters)
  self:assert_equal(true, parameters[1])
end

function T:test_parameters_are_numbered_depth_first_left_to_right_not_in_text_order()
  -- the walk reaches the input (the WHERE) before the items of the projection
  local q = from(users):selection(users.age:greater_than(18)):projection(users.age:plus(5):rename("later"))
  local text, parameters = translate(q)
  self:assert_equal('SELECT "users"."age" + $2 AS "later" FROM "users" WHERE "users"."age" > $1', text)
  self:assert_equal(18, parameters[1])
  self:assert_equal(5, parameters[2])
end

function T:test_a_parameter_node_used_twice_is_one_placeholder()
  local p = query.parameter("x")
  local text, parameters = translate(from(users):selection(query.disjunction(users.email:equals(p), users.id:equals(p))))
  self:assert_equal('SELECT * FROM "users" WHERE "users"."email" = $1 OR "users"."id" = $1', text)
  self:assert_equal(1, #parameters)
end

function T:test_parentheses_only_where_precedence_needs_them()
  local q = from(users):selection(query.conjunction(
    query.disjunction(users.age:less_than(10), users.age:greater_than(60)),
    users.active:equals(true),
    users.email:is_null():negation()))
  self:assert_equal('SELECT * FROM "users" WHERE ("users"."age" < $1 OR "users"."age" > $2) AND "users"."active" = $3 '
    .. 'AND NOT ("users"."email" IS NULL)', (translate(q)))
  local arithmetic = from(users):projection(users.age:minus(users.id:minus(1)):times(2):rename("n"))
  self:assert_equal('SELECT ("users"."age" - ("users"."id" - $1)) * $2 AS "n" FROM "users"', (translate(arithmetic)))
end

function T:test_two_selections_are_joined_with_and()
  -- an ordering of an ordering is refused by `query` (`ordering_of_ordering`): there is no "outer ordering wins"
  local q = from(users):selection(users.age:greater_than(1)):selection(users.active:equals(true))
    :ordering(users.email:descending())
  self:assert_equal('SELECT * FROM "users" WHERE "users"."age" > $1 AND "users"."active" = $2 ORDER BY "users"."email" DESC',
    (translate(q)))
end

function T:test_between_in_list_like_and_is_not_null()
  local q = from(users):selection(query.conjunction(users.age:between(1, 9), users.id:in_list({ 1, 2 }),
    users.email:like("a%", "!"), users.email:is_not_null()))
  local text, parameters = translate(q)
  self:assert_equal('SELECT * FROM "users" WHERE "users"."age" BETWEEN $1 AND $2 AND "users"."id" IN ($3, $4) '
    .. "AND \"users\".\"email\" LIKE $5 ESCAPE '!' AND \"users\".\"email\" IS NOT NULL", text)
  self:assert_equal(5, #parameters)
end

function T:test_distinct_grouping_having_and_aggregates()
  local q = from(orders):grouping(orders.user_id):having(query.sum(orders.total):greater_than(100))
    :projection(orders.user_id, query.count():rename("n"), query.count_distinct(orders.id), query.average(orders.total),
      query.minimum(orders.total), query.maximum(orders.total)):distinct()
  self:assert_equal('SELECT DISTINCT "orders"."user_id", COUNT(*) AS "n", COUNT(DISTINCT "orders"."id"), AVG("orders"."total"), '
    .. 'MIN("orders"."total"), MAX("orders"."total") FROM "orders" GROUP BY "orders"."user_id" '
    .. 'HAVING SUM("orders"."total") > $1', (translate(q)))
end

function T:test_joins()
  local on = users.id:equals(orders.user_id)
  self:assert_equal('SELECT * FROM "users" INNER JOIN "orders" ON "users"."id" = "orders"."user_id"',
    (translate(from(users):join(orders, on))))
  self:assert_equal('SELECT * FROM "users" LEFT JOIN "orders" ON "users"."id" = "orders"."user_id"',
    (translate(from(users):left_join(orders, on))))
  self:assert_equal('SELECT * FROM "users" RIGHT JOIN "orders" ON "users"."id" = "orders"."user_id"',
    (translate(from(users):right_join(orders, on))))
  self:assert_equal('SELECT * FROM "users" FULL JOIN "orders" ON "users"."id" = "orders"."user_id"',
    (translate(from(users):full_join(orders, on))))
  self:assert_equal('SELECT * FROM "users" CROSS JOIN "orders"', (translate(from(users):cross_join(orders))))
  local items = query.relation("items", { attribute_names = { "order_id" } })
  local nested = from(users):join(from(orders):join(items, orders.id:equals(items.order_id)), on)
  self:assert_equal('SELECT * FROM "users" INNER JOIN ("orders" INNER JOIN "items" ON "orders"."id" = "items"."order_id") '
    .. 'ON "users"."id" = "orders"."user_id"', (translate(nested)))
end

function T:test_set_operators_and_derived_tables()
  local ids = from(users):projection(users.id)
  local other = from(orders):projection(orders.user_id)
  self:assert_equal('(SELECT "users"."id" FROM "users") UNION (SELECT "orders"."user_id" FROM "orders")',
    (translate(ids:union(other))))
  self:assert_equal('(SELECT "users"."id" FROM "users") INTERSECT ALL (SELECT "orders"."user_id" FROM "orders")',
    (translate(ids:intersection_all(other))))
  self:assert_equal('(SELECT "users"."id" FROM "users") EXCEPT (SELECT "orders"."user_id" FROM "orders") LIMIT 3',
    (translate(ids:difference(other):limit(3))))
  local derived = query.relation(ids, { alias = "d" })
  self:assert_equal('SELECT "d"."id" FROM (SELECT "users"."id" FROM "users") AS "d" WHERE "d"."id" > $1',
    (translate(from(derived):selection(derived.id:greater_than(3)):projection(derived.id))))
end

function T:test_sub_queries()
  local function active() return from(users):selection(users.active:equals(true)):projection(users.id) end
  local q = from(orders):selection(query.conjunction(orders.user_id:in_query(active()), active():exists(),
    orders.total:greater_than(active():scalar())))
  self:assert_equal('SELECT * FROM "orders" WHERE "orders"."user_id" IN (SELECT "users"."id" FROM "users" WHERE "users"."active" = $1) '
    .. 'AND EXISTS (SELECT "users"."id" FROM "users" WHERE "users"."active" = $2) '
    .. 'AND "orders"."total" > (SELECT "users"."id" FROM "users" WHERE "users"."active" = $3)', (translate(q)))
end

function T:test_common_table_expressions()
  local big = query.common_table("big", from(orders):selection(orders.total:greater_than(10)):projection(orders.user_id),
    { attribute_names = { "user_id" } })
  local ref = big:relation()
  local text, parameters = translate(query.with({ big }, from(ref):projection(ref.user_id)))
  self:assert_equal('WITH "big" ("user_id") AS (SELECT "orders"."user_id" FROM "orders" WHERE "orders"."total" > $1) '
    .. 'SELECT "big"."user_id" FROM "big"', text)
  self:assert_equal(10, parameters[1])
end

function T:test_a_raw_fragment_binds_its_placeholders_and_collapses_double_question_marks()
  local q = from(users):selection(query.raw("data ?? ? AND age > ?", { "k", 3 }))
  local text, parameters = translate(q)
  self:assert_equal('SELECT * FROM "users" WHERE data ? $1 AND age > $2', text)
  self:assert_equal("k", parameters[1])
  self:assert_equal(3, parameters[2])
end

function T:test_a_clause_out_of_order_is_refused_not_guessed()
  raises(self, "unsupported_shape", function() return translate(from(users):limit(3):selection(users.active:equals(true))) end)
  raises(self, "unsupported_shape", function() return translate(from(users):projection(users.id):projection(users.id)) end)
end

function T:test_a_rename_outside_an_item_is_refused()
  raises(self, "misplaced_rename", function() return translate(from(users):selection(users.id:rename("x"):equals(1))) end)
end

function T:test_a_node_is_required()
  self:assert_error(function() return sql.dialect.translate(descriptor, "SELECT 1") end)
end

function T:test_translation_is_deterministic()
  local q = from(users):selection(users.age:greater_than(3)):projection(users.id)
  local first = translate(q)
  self:assert_equal(first, (translate(q)))
end

-- Data manipulation ----------------------------------------------------------------------------------------------------

function T:test_insert_values_and_returning()
  local q = query.insert(users, { "email", "active", "age" }):values({ "a@x", true, query.null }, { "b@x", false, query.default })
    :returning(users.id)
  local text, parameters = translate(q)
  self:assert_equal('INSERT INTO "users" ("email", "active", "age") VALUES ($1, $2, NULL), ($3, $4, DEFAULT) '
    .. 'RETURNING "users"."id"', text)
  self:assert_equal("b@x", parameters[3])
end

function T:test_insert_from_a_query()
  local q = query.insert(orders, { "user_id" }):from(from(users):selection(users.active:equals(true)):projection(users.id))
  self:assert_equal('INSERT INTO "orders" ("user_id") SELECT "users"."id" FROM "users" WHERE "users"."active" = $1',
    (translate(q)))
end

function T:test_an_insert_without_a_source_is_refused()
  incomplete(self, "source", function() return translate(query.insert(users, { "email" })) end)
end

function T:test_update_and_delete()
  local update = query.update(users, { email = "n@x", age = users.age:plus(1) }):where(users.id:equals(7)):returning(users.id)
  local text, parameters = translate(update)
  self:assert_equal('UPDATE "users" SET "age" = "users"."age" + $1, "email" = $2 WHERE "users"."id" = $3 '
    .. 'RETURNING "users"."id"', text)
  self:assert_equal(7, parameters[3])
  self:assert_equal('DELETE FROM "users" WHERE "users"."active" = $1', (translate(query.delete(users):where(users.active:equals(false)))))
  self:assert_equal('DELETE FROM "users"', (translate(query.delete(users):unrestricted())))
  self:assert_equal('UPDATE "users" SET "active" = $1', (translate(query.update(users, { active = false }):unrestricted())))
end

function T:test_an_unrestricted_update_or_delete_is_refused()
  incomplete(self, "where", function() return translate(query.delete(users)) end)
  incomplete(self, "where", function() return translate(query.update(users, { active = false })) end)
end

-- Definitions ----------------------------------------------------------------------------------------------------------

function T:test_create_relation_with_constraints_and_default()
  local t = query.definition.types
  local accounts = query.relation("accounts", { database_schema = "app" })
  local q = query.definition.create_relation(accounts,
    query.definition.attribute_definition("id", t.big_integer, { identity = true, not_null = true }),
    query.definition.attribute_definition("name", t.varchar(80), { not_null = true, default = "anon" }),
    query.definition.attribute_definition("balance", t.decimal(12, 2), { default = 0 }),
    query.definition.attribute_definition("created", t.timestamp_with_time_zone, { default = query.raw("CURRENT_TIMESTAMP") }),
    query.definition.attribute_definition("owner_id", t.uuid),
    query.definition.primary_key({ "id" }, { name = "pk_accounts" }),
    query.definition.unique({ "name" }),
    query.definition.foreign_key({ "owner_id" }, "owners", { "id" }, { on_delete = "cascade" }),
    query.definition.check(accounts["balance"]:greater_than_or_equal(0)))
  local text, parameters = translate(q)
  self:assert_equal('CREATE TABLE "app"."accounts" ("id" BIGINT GENERATED BY DEFAULT AS IDENTITY NOT NULL, '
    .. "\"name\" VARCHAR(80) NOT NULL DEFAULT 'anon', \"balance\" NUMERIC(12, 2) DEFAULT 0, "
    .. '"created" TIMESTAMP WITH TIME ZONE DEFAULT (CURRENT_TIMESTAMP), "owner_id" UUID, '
    .. 'CONSTRAINT "pk_accounts" PRIMARY KEY ("id"), UNIQUE ("name"), '
    .. 'FOREIGN KEY ("owner_id") REFERENCES "owners" ("id") ON DELETE CASCADE ON UPDATE NO ACTION, '
    .. 'CHECK ("accounts"."balance" >= 0))', text)
  self:assert_equal(0, #parameters)
end

function T:test_drop_rename_and_indexes()
  self:assert_equal('DROP TABLE IF EXISTS "users"', (translate(query.definition.drop_relation("users", { if_exists = true }))))
  self:assert_equal('DROP TABLE "users"', (translate(query.definition.drop_relation("users"))))
  self:assert_equal('ALTER TABLE "users" RENAME TO "people"', (translate(query.definition.rename_relation("users", "people"))))
  self:assert_equal('CREATE UNIQUE INDEX "ix" ON "users" ("email", "age" DESC)',
    (translate(query.definition.create_index("ix", users, { "email", users.age:descending() }, { unique = true }))))
  self:assert_equal('DROP INDEX IF EXISTS "ix"', (translate(query.definition.drop_index("ix", "users", { if_exists = true }))))
  self:assert_equal("CREATE EXTENSION x", (translate(query.definition.raw_definition("CREATE EXTENSION x"))))
end

function T:test_alter_relation_gives_one_statement_per_alteration()
  local t = query.definition.types
  local q = query.definition.alter_relation("users",
    query.definition.add_attribute(query.definition.attribute_definition("nick", t.text, { not_null = true, default = "n" })),
    query.definition.drop_attribute("age"),
    query.definition.rename_attribute("email", "mail"),
    query.definition.alter_attribute("active", { type = t.boolean, not_null = true, default = true }),
    query.definition.alter_attribute("nick", { drop_default = true }))
  local _, _, statements = translate(q)
  local texts = {}
  for index, statement in ipairs(statements) do texts[index] = statement.text end
  self:assert_equal({
    "ALTER TABLE \"users\" ADD COLUMN \"nick\" TEXT NOT NULL DEFAULT 'n'",
    'ALTER TABLE "users" DROP COLUMN "age"',
    'ALTER TABLE "users" RENAME COLUMN "email" TO "mail"',
    'ALTER TABLE "users" ALTER COLUMN "active" TYPE BOOLEAN, ALTER COLUMN "active" SET NOT NULL, '
      .. 'ALTER COLUMN "active" SET DEFAULT TRUE',
    'ALTER TABLE "users" ALTER COLUMN "nick" DROP DEFAULT',
  }, texts)
end

-- Hostile input ----------------------------------------------------------------------------------------------------------

function T:test_hostile_names_are_quoted_with_the_quote_doubled()
  local hostile = 'x"; DROP TABLE users; --'
  local doubled = '"x""; DROP TABLE users; --"'
  local relation = query.relation(hostile, { attribute_names = { hostile }, database_schema = hostile, alias = hostile })
  local select = from(relation):selection(relation[hostile]:equals(1)):projection(relation[hostile]:rename(hostile))
  self:assert_equal(("SELECT %s.%s AS %s FROM %s.%s AS %s WHERE %s.%s = $1"):format(doubled, doubled, doubled, doubled, doubled,
    doubled, doubled, doubled), (translate(select)))
  local target = query.relation(hostile, { attribute_names = { hostile }, database_schema = hostile })
  self:assert_equal(("UPDATE %s.%s SET %s = $1 WHERE %s.%s = $2"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.update(target, { [hostile] = 1 }):where(target[hostile]:equals(2)))))
  self:assert_equal(("CREATE TABLE %s.%s (%s TEXT, CONSTRAINT %s UNIQUE (%s))"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.definition.create_relation(target, query.definition.attribute_definition(hostile, query.definition.types.text),
      query.definition.unique({ hostile }, { name = hostile })))))
  self:assert_equal(("ALTER TABLE %s RENAME COLUMN %s TO %s"):format(doubled, doubled, '"y"'),
    (translate(query.definition.alter_relation(hostile, query.definition.rename_attribute(hostile, "y")))))
end

function T:test_a_hostile_value_is_never_written_into_a_query()
  local hostile = "x'; DROP TABLE users; --"
  local text, parameters = translate(from(users):selection(users.email:equals(hostile)))
  self:assert_equal('SELECT * FROM "users" WHERE "users"."email" = $1', text)
  self:assert_equal(hostile, parameters[1])
  self:assert_true(not text:find("DROP", 1, true))
end

function T:test_hostile_string_constants_are_escaped_inline()
  local function default(value)
    local text = translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.text, { default = value })))
    return text
  end
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT 'it''s')]], default("it's"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT '''; DROP TABLE t; --')]], default("'; DROP TABLE t; --"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT E'\\''; DROP TABLE t; --')]], default("\\'; DROP TABLE t; --"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT E'a\\b')]], default("a\\b"))
  self:assert_equal([[CREATE TABLE "t" ("a" TEXT DEFAULT 'line
two')]], default("line\ntwo"))
end

function T:test_constants_of_every_type_are_written_without_locale_dependence()
  local function check(value)
    return translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.integer, { default = value })))
  end
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT 5)', (check(5)))
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT (-5))', (check(-5)))
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT 0.5)', (check(0.5)))
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT 0.10000000000000001)', (check(0.1)))
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT TRUE)', (check(true)))
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT NULL)', (check(query.null)))
  self:assert_equal('CREATE TABLE "t" ("a" INTEGER DEFAULT (a ? b))',
    (check(query.raw("a ?? b"))))
end

-- connection:execute(expression) ---------------------------------------------------------------------------------------

function T:test_a_connection_translates_with_the_dialect_of_its_descriptor_and_binds_the_parameters()
  local connection = sql.FakeDriver({ dialect = "postgresql" }):connect("x")
  connection:query(from(users):selection(users.email:equals("a'b")):projection(users.id))
  connection:execute(query.delete(users):where(users.id:equals(4)))
  self:assert_equal('SELECT "users"."id" FROM "users" WHERE "users"."email" = $1', connection.statements[1].text)
  self:assert_equal("a'b", connection.statements[1].parameters[1])
  self:assert_equal('DELETE FROM "users" WHERE "users"."id" = $1', connection.statements[2].text)
  self:assert_equal(4, connection.statements[2].parameters[1])
end

function T:test_a_connection_sends_every_statement_of_an_alteration()
  local connection = sql.FakeDriver({ dialect = "postgresql" }):connect("x")
  connection:execute(query.definition.alter_relation("users", query.definition.drop_attribute("a"), query.definition.drop_attribute("b")))
  self:assert_equal(2, #connection.statements)
end

function T:test_a_dialect_without_translator_is_refused_before_sending()
  local connection = sql.FakeDriver({ dialect = "fake" }):connect("x")
  raises(self, "unsupported_dialect", function() return connection:execute(from(users)) end)
  self:assert_equal(0, #connection.statements)
end

function T:test_text_statements_still_pass_through()
  local connection = sql.FakeDriver():connect("x")
  connection:execute("SELECT 1", {})
  self:assert_equal("SELECT 1", connection.statements[1].text)
end

return core.finalise(T)
