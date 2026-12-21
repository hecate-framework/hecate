---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- Golden SQL of the MariaDB translator (MySQL's, plus RETURNING from 10.5 and the IF [NOT] EXISTS of indexes).
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local from = query.from
local sql = require("hecate.sql")
local T = test.Case("SqlMariaDbDialectTest")

local descriptor = { dialect = "mariadb", version = "10.11.6-MariaDB" }

local function translate(expression, given)
  local statements = sql.dialect.translate(given or descriptor, expression)
  return statements[1].text, statements[1].parameters, statements
end

local function raises(case, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, sql.TranslationError), tostring(err))
  case:assert_equal(reason, err.context.reason)
  case:assert_equal("mariadb", err.context.dialect)
end

local users = query.relation("users", { attribute_names = { "id", "email", "age", "active" } })

function T:test_it_writes_what_mysql_writes()
  local q = from(users):selection(users.age:greater_than(18)):projection(users.age:plus(5):rename("later"))
    :ordering(users.id:ascending("last")):offset(2):limit(3)
  local text, parameters = translate(q)
  self:assert_equal("SELECT `users`.`age` + ? AS `later` FROM `users` WHERE `users`.`age` > ? "
    .. "ORDER BY CASE WHEN `users`.`id` IS NULL THEN 1 ELSE 0 END ASC, `users`.`id` ASC LIMIT 3 OFFSET 2", text)
  self:assert_equal({ 5, 18 }, parameters)
end

function T:test_insert_and_delete_returning_from_10_5()
  local insert = query.insert(users, { "email" }):values({ "a@x" }):returning(users.id, users.email:rename("mail"))
  local text, parameters = translate(insert)
  self:assert_equal("INSERT INTO `users` (`email`) VALUES (?) RETURNING `users`.`id`, `users`.`email` AS `mail`", text)
  self:assert_equal({ "a@x" }, parameters)
  self:assert_equal("DELETE FROM `users` WHERE `users`.`id` = ? RETURNING `users`.`id`",
    (translate(query.delete(users):where(users.id:equals(4)):returning(users.id))))
  -- the replication prefix of the version is ignored
  self:assert_equal("INSERT INTO `users` (`email`) VALUES (?) RETURNING `users`.`id`, `users`.`email` AS `mail`",
    (translate(insert, { dialect = "mariadb", version = "5.5.5-10.5.0-MariaDB" })))
end

function T:test_returning_is_refused_before_10_5_and_when_the_version_is_unknown()
  local insert = query.insert(users, { "email" }):values({ "a@x" }):returning(users.id)
  raises(self, "unsupported_capability", function() return translate(insert, { dialect = "mariadb", version = "10.4.32-MariaDB" }) end)
  raises(self, "unsupported_capability", function() return translate(insert, { dialect = "mariadb" }) end)
  raises(self, "unsupported_capability", function() return translate(insert, { dialect = "mariadb", version = "0" }) end)
end

function T:test_the_reported_capability_decides_when_it_is_a_boolean()
  local insert = query.insert(users, { "email" }):values({ "a@x" }):returning(users.id)
  raises(self, "unsupported_capability", function()
    return translate(insert, { dialect = "mariadb", version = "11.0.0", capabilities = { returning = false } })
  end)
  self:assert_equal("INSERT INTO `users` (`email`) VALUES (?) RETURNING `users`.`id`",
    (translate(insert, { dialect = "mariadb", capabilities = { returning = true } })))
end

function T:test_an_update_never_returns()
  local update = query.update(users, { active = false }):unrestricted():returning(users.id)
  raises(self, "unsupported_capability", function() return translate(update) end)
  raises(self, "unsupported_capability", function()
    return translate(update, { dialect = "mariadb", version = "11.4.0", capabilities = { returning = true } })
  end)
end

function T:test_indexes_are_dropped_conditionally()
  self:assert_equal("CREATE INDEX `ix` ON `users` (`email`)",
    (translate(query.definition.create_index("ix", users, { "email" }))))
  self:assert_equal("DROP INDEX IF EXISTS `ix` ON `users`", (translate(query.definition.drop_index("ix", "users", { if_exists = true }))))
end

function T:test_hostile_names_are_quoted_with_the_backtick_doubled()
  local hostile = "x`; DROP TABLE users; --"
  local doubled = "`x``; DROP TABLE users; --`"
  local relation = query.relation(hostile, { attribute_names = { hostile }, database_schema = hostile, alias = hostile })
  local select = from(relation):selection(relation[hostile]:equals(1)):projection(relation[hostile]:rename(hostile))
  self:assert_equal(("SELECT %s.%s AS %s FROM %s.%s AS %s WHERE %s.%s = ?"):format(doubled, doubled, doubled, doubled, doubled,
    doubled, doubled, doubled), (translate(select)))
  local target = query.relation(hostile, { attribute_names = { hostile }, database_schema = hostile })
  self:assert_equal(("INSERT INTO %s.%s (%s) VALUES (?) RETURNING %s.%s"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.insert(target, { hostile }):values({ 1 }):returning(target[hostile]))))
end

function T:test_hostile_string_constants_escape_the_quote_and_the_backslash()
  local function default(value)
    local text = translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.text, { default = value })))
    return text
  end
  self:assert_equal("CREATE TABLE `t` (`a` LONGTEXT DEFAULT ('it''s'))", default("it's"))
  self:assert_equal("CREATE TABLE `t` (`a` LONGTEXT DEFAULT ('\\\\''; DROP TABLE t; --'))", default("\\'; DROP TABLE t; --"))
  self:assert_equal("CREATE TABLE `t` (`a` LONGTEXT DEFAULT ('a\\nb'))", default("a\nb"))
end

return core.finalise(T)
