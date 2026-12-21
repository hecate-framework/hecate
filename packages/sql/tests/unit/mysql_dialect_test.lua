---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- Golden SQL of the MySQL translator.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local T = test.Case("SqlMySqlDialectTest")

local descriptor = { dialect = "mysql", version = "8.0.36" }

local function translate(expression, given)
  local statements = sql.dialect.translate(given or descriptor, expression)
  return statements[1].text, statements[1].parameters, statements
end

local function raises(case, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, sql.TranslationError), tostring(err))
  case:assert_equal(reason, err.context.reason)
  case:assert_equal("mysql", err.context.dialect)
end

local users = query.relation("users", { attribute_names = { "id", "email", "age", "active" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

function T:test_identifiers_are_backticked_and_placeholders_are_positional()
  local q = query.from(users):selection(users.active:equals(true)):projection(users.id, users.email:rename("mail"))
    :ordering(users.id:descending()):offset(5):limit(20)
  local text, parameters = translate(q)
  self:assert_equal("SELECT `users`.`id`, `users`.`email` AS `mail` FROM `users` WHERE `users`.`active` = ? "
    .. "ORDER BY `users`.`id` DESC LIMIT 20 OFFSET 5", text)
  self:assert_equal({ true }, parameters)
end

function T:test_parameters_are_bound_in_the_order_of_the_text_not_of_the_walk()
  -- the walk reaches the input (the WHERE) first, the text writes the projection first
  local q = query.from(users):selection(users.age:greater_than(18)):projection(users.age:plus(5):rename("later"))
  local text, parameters = translate(q)
  self:assert_equal("SELECT `users`.`age` + ? AS `later` FROM `users` WHERE `users`.`age` > ?", text)
  self:assert_equal({ 5, 18 }, parameters)
end

function T:test_a_parameter_node_used_twice_is_bound_twice()
  local p = query.parameter("x")
  local text, parameters = translate(query.from(users):selection(query.disjunction(users.email:equals(p), users.id:equals(p))))
  self:assert_equal("SELECT * FROM `users` WHERE `users`.`email` = ? OR `users`.`id` = ?", text)
  self:assert_equal({ "x", "x" }, parameters)
end

function T:test_a_raw_fragment_and_sub_queries_keep_the_text_order()
  local active = query.from(users):selection(users.email:equals("e")):projection(users.id)
  local q = query.from(orders):selection(query.conjunction(query.raw("t ?? ? AND u > ?", { "a", "b" }), orders.user_id:in_query(active)))
  local text, parameters = translate(q)
  self:assert_equal("SELECT * FROM `orders` WHERE (t ? ? AND u > ?) AND `orders`.`user_id` IN "
    .. "(SELECT `users`.`id` FROM `users` WHERE `users`.`email` = ?)", text)
  self:assert_equal({ "a", "b", "e" }, parameters)
end

function T:test_an_offset_without_a_limit_gets_the_largest_limit()
  self:assert_equal("SELECT * FROM `users` LIMIT 18446744073709551615 OFFSET 3", (translate(query.from(users):offset(3))))
  self:assert_equal("SELECT * FROM `users` LIMIT 2", (translate(query.from(users):limit(2))))
end

function T:test_nulls_ordering_is_emulated_where_it_is_not_the_default()
  local function order(key) return (translate(query.from(users):ordering(key))) end
  self:assert_equal("SELECT * FROM `users` ORDER BY `users`.`age` ASC", order(users.age:ascending("first")))
  self:assert_equal("SELECT * FROM `users` ORDER BY CASE WHEN `users`.`age` IS NULL THEN 1 ELSE 0 END ASC, `users`.`age` ASC",
    order(users.age:ascending("last")))
  self:assert_equal("SELECT * FROM `users` ORDER BY CASE WHEN `users`.`age` IS NULL THEN 0 ELSE 1 END ASC, `users`.`age` DESC",
    order(users.age:descending("first")))
  self:assert_equal("SELECT * FROM `users` ORDER BY `users`.`age` DESC", order(users.age:descending("last")))
end

function T:test_joins_set_operators_and_common_table_expressions()
  local on = users.id:equals(orders.user_id)
  self:assert_equal("SELECT * FROM `users` LEFT JOIN `orders` ON `users`.`id` = `orders`.`user_id`",
    (translate(query.from(users):left_join(orders, on))))
  raises(self, "unsupported_feature", function() return translate(query.from(users):full_join(orders, on)) end)
  local ids, other = query.from(users):projection(users.id), query.from(orders):projection(orders.user_id)
  self:assert_equal("(SELECT `users`.`id` FROM `users`) UNION ALL (SELECT `orders`.`user_id` FROM `orders`)",
    (translate(ids:union_all(other))))
  local big = query.common_table("big", query.from(orders):projection(orders.user_id), { attribute_names = { "user_id" } })
  local ref = big:relation()
  self:assert_equal("WITH `big` (`user_id`) AS (SELECT `orders`.`user_id` FROM `orders`) SELECT `big`.`user_id` FROM `big`",
    (translate(query.with({ big }, query.from(ref):projection(ref.user_id)))))
end

-- RETURNING ------------------------------------------------------------------------------------------------------------

function T:test_returning_is_refused_whatever_the_server_reports()
  local insert = query.insert(users, { "email" }):values({ "a@x" }):returning(users.id)
  raises(self, "unsupported_capability", function() return translate(insert) end)
  raises(self, "unsupported_capability", function()
    return translate(insert, { dialect = "mysql", version = "9.0.0", capabilities = { returning = true } })
  end)
  raises(self, "unsupported_capability", function()
    return translate(query.delete(users):unrestricted():returning(users.id))
  end)
end

function T:test_data_manipulation_without_returning()
  local insert = query.insert(users, { "email", "active" }):values({ "a@x", query.default }, { "b@x", true })
  local text, parameters = translate(insert)
  self:assert_equal("INSERT INTO `users` (`email`, `active`) VALUES (?, DEFAULT), (?, ?)", text)
  self:assert_equal({ "a@x", "b@x", true }, parameters)
  local update = query.update(users, { email = "n@x", age = users.age:plus(1) }):where(users.id:equals(7))
  text, parameters = translate(update)
  self:assert_equal("UPDATE `users` SET `age` = `users`.`age` + ?, `email` = ? WHERE `users`.`id` = ?", text)
  self:assert_equal({ 1, "n@x", 7 }, parameters)
  self:assert_equal("DELETE FROM `users`", (translate(query.delete(users):unrestricted())))
  local err = self:assert_error(function() return translate(query.delete(users)) end)
  self:assert_equal("incomplete_statement", err.context.reason)
end

-- Definitions ----------------------------------------------------------------------------------------------------------

function T:test_create_relation()
  local t = query.definition.types
  local accounts = query.relation("accounts", { database_schema = "app" })
  local q = query.definition.create_relation(accounts,
    query.definition.attribute_definition("id", t.big_integer, { identity = true, not_null = true }),
    query.definition.attribute_definition("name", t.varchar(80), { not_null = true, default = "anon" }),
    query.definition.attribute_definition("bio", t.text, { default = "none" }),
    query.definition.attribute_definition("balance", t.decimal(12, 2), { default = 0 }),
    query.definition.attribute_definition("created", t.timestamp_with_time_zone, { default = query.raw("CURRENT_TIMESTAMP") }),
    query.definition.attribute_definition("owner_id", t.uuid),
    query.definition.primary_key({ "id" }, { name = "pk_accounts" }),
    query.definition.foreign_key({ "owner_id" }, "owners", { "id" }, { on_delete = "cascade" }))
  self:assert_equal("CREATE TABLE `app`.`accounts` (`id` BIGINT AUTO_INCREMENT NOT NULL, "
    .. "`name` VARCHAR(80) NOT NULL DEFAULT 'anon', `bio` LONGTEXT DEFAULT ('none'), `balance` DECIMAL(12, 2) DEFAULT 0, "
    .. "`created` TIMESTAMP(6) DEFAULT (CURRENT_TIMESTAMP), `owner_id` CHAR(36), "
    .. "CONSTRAINT `pk_accounts` PRIMARY KEY (`id`), "
    .. "FOREIGN KEY (`owner_id`) REFERENCES `owners` (`id`) ON DELETE CASCADE ON UPDATE NO ACTION)", (translate(q)))
  raises(self, "unsupported_feature", function()
    return translate(query.definition.create_relation("t", query.definition.attribute_definition("a", t.integer),
      query.definition.foreign_key({ "a" }, "o", { "id" }, { on_delete = "set_default" })))
  end)
end

function T:test_drop_rename_and_indexes()
  self:assert_equal("DROP TABLE IF EXISTS `users`", (translate(query.definition.drop_relation("users", { if_exists = true }))))
  self:assert_equal("ALTER TABLE `users` RENAME TO `people`", (translate(query.definition.rename_relation("users", "people"))))
  self:assert_equal("CREATE UNIQUE INDEX `ix` ON `users` (`email`, `age` DESC)",
    (translate(query.definition.create_index("ix", users, { "email", users.age:descending() }, { unique = true }))))
  self:assert_equal("DROP INDEX `ix` ON `users`", (translate(query.definition.drop_index("ix", "users"))))
  raises(self, "unsupported_feature", function() return translate(query.definition.drop_index("ix", "users", { if_exists = true })) end)
end

function T:test_alter_relation()
  local t = query.definition.types
  local q = query.definition.alter_relation("users",
    query.definition.add_attribute(query.definition.attribute_definition("nick", t.text, { not_null = true })),
    query.definition.drop_attribute("age"),
    query.definition.rename_attribute("email", "mail"),
    query.definition.alter_attribute("nick", { default = "n" }),
    query.definition.alter_attribute("active", { drop_default = true }))
  local _, _, statements = translate(q)
  local texts = {}
  for index, statement in ipairs(statements) do texts[index] = statement.text end
  self:assert_equal({
    "ALTER TABLE `users` ADD COLUMN `nick` LONGTEXT NOT NULL",
    "ALTER TABLE `users` DROP COLUMN `age`",
    "ALTER TABLE `users` RENAME COLUMN `email` TO `mail`",
    "ALTER TABLE `users` ALTER COLUMN `nick` SET DEFAULT ('n')",
    "ALTER TABLE `users` ALTER COLUMN `active` DROP DEFAULT",
  }, texts)
  raises(self, "unsupported_feature", function()
    return translate(query.definition.alter_relation("users", query.definition.alter_attribute("active", { type = t.boolean })))
  end)
end

-- Hostile input ----------------------------------------------------------------------------------------------------------

function T:test_hostile_names_are_quoted_with_the_backtick_doubled()
  local hostile = "x`; DROP TABLE users; --"
  local doubled = "`x``; DROP TABLE users; --`"
  local relation = query.relation(hostile, { database_schema = hostile, alias = hostile, attribute_names = { hostile } })
  local select = query.from(relation):selection(relation[hostile]:equals(1)):projection(relation[hostile]:rename(hostile))
  self:assert_equal(("SELECT %s.%s AS %s FROM %s.%s AS %s WHERE %s.%s = ?"):format(doubled, doubled, doubled, doubled, doubled,
    doubled, doubled, doubled), (translate(select)))
  local target = query.relation(hostile, { database_schema = hostile, attribute_names = { hostile } })
  self:assert_equal(("UPDATE %s.%s SET %s = ? WHERE %s.%s = ?"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.update(target, { [hostile] = 1 }):where(target[hostile]:equals(2)))))
  self:assert_equal(("CREATE TABLE %s.%s (%s LONGTEXT, CONSTRAINT %s UNIQUE (%s))"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.definition.create_relation(target, query.definition.attribute_definition(hostile, query.definition.types.text),
      query.definition.unique({ hostile }, { name = hostile })))))
  self:assert_equal(("DROP INDEX %s ON %s"):format(doubled, doubled), (translate(query.definition.drop_index(hostile, hostile))))
  -- the double quote is no quote character here, and a backtick of the other dialects is just a character
  self:assert_equal('SELECT * FROM `a"b`', (translate(query.from(query.relation('a"b')))))
end

function T:test_a_hostile_value_is_never_written_into_a_query()
  local hostile = "x'; DROP TABLE users; --"
  local text, parameters = translate(query.from(users):selection(users.email:equals(hostile)))
  self:assert_equal("SELECT * FROM `users` WHERE `users`.`email` = ?", text)
  self:assert_equal({ hostile }, parameters)
  self:assert_true(not text:find("DROP", 1, true))
end

function T:test_hostile_string_constants_escape_the_quote_and_the_backslash()
  local function default(value)
    local text = translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.integer, { default = value })))
    return text
  end
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT 'it''s')", default("it's"))
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT '''; DROP TABLE t; --')", default("'; DROP TABLE t; --"))
  -- a backslash before a quote must not swallow the doubled quote: \' becomes \\'' (a backslash, then a quote)
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT '\\\\''; DROP TABLE t; --')", default("\\'; DROP TABLE t; --"))
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT 'a\\\\b')", default("a\\b"))
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT 'one\\ntwo\\rthree\\Zfour')", default("one\ntwo\rthree\26four"))
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT 'say \"hi\"')", default('say "hi"'))
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT (-5))", default(-5))
  self:assert_equal("CREATE TABLE `t` (`a` INT DEFAULT TRUE)", default(true))
end

function T:test_a_like_escape_is_a_literal_too()
  local text = translate(query.from(users):selection(users.email:like("a%", "\\")))
  self:assert_equal("SELECT * FROM `users` WHERE `users`.`email` LIKE ? ESCAPE '\\\\'", text)
end

function T:test_translation_is_deterministic()
  local q = query.from(users):selection(users.age:greater_than(3)):projection(users.id)
  local first = translate(q)
  self:assert_equal(first, (translate(q)))
end

function T:test_a_connection_binds_the_parameters_in_order()
  local connection = sql.FakeDriver({ dialect = "mysql" }):connect("x")
  connection:query(query.from(users):selection(users.email:equals("a'b")):projection(users.age:plus(1)))
  self:assert_equal("SELECT `users`.`age` + ? FROM `users` WHERE `users`.`email` = ?", connection.statements[1].text)
  self:assert_equal({ 1, "a'b" }, connection.statements[1].parameters)
end

return core.finalise(T)
