---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- Golden SQL of the SQL Server translator.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local T = test.Case("SqlSqlServerDialectTest")

local descriptor = { dialect = "sqlserver", version = "16.0.1000" }

local function translate(expression, given)
  local statements = sql.dialect.translate(given or descriptor, expression)
  return statements[1].text, statements[1].parameters, statements
end

local function raises(case, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, sql.TranslationError), tostring(err))
  case:assert_equal(reason, err.context.reason)
  case:assert_equal("sqlserver", err.context.dialect)
end

local users = query.relation("users", { attribute_names = { "id", "email", "age", "active" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

function T:test_brackets_named_placeholders_and_bit_constants()
  local q = query.from(users):selection(users.active:equals(true)):projection(users.id, users.email:rename("mail"))
    :ordering(users.id:descending())
  local text, parameters = translate(q)
  self:assert_equal("SELECT [users].[id], [users].[email] AS [mail] FROM [users] WHERE [users].[active] = @p1 "
    .. "ORDER BY [users].[id] DESC", text)
  self:assert_equal({ true }, parameters)
  local p = query.parameter("x")
  text, parameters = translate(query.from(users):selection(query.disjunction(users.email:equals(p), users.id:equals(p))))
  self:assert_equal("SELECT * FROM [users] WHERE [users].[email] = @p1 OR [users].[id] = @p1", text)
  self:assert_equal({ "x" }, parameters)
  text = translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.boolean, { default = true })))
  self:assert_equal("CREATE TABLE [t] ([a] BIT DEFAULT 1)", text)
end

function T:test_paging_is_offset_fetch_and_needs_an_ordering()
  local ordered = query.from(users):ordering(users.id:ascending())
  self:assert_equal("SELECT * FROM [users] ORDER BY [users].[id] ASC OFFSET 0 ROWS FETCH NEXT 10 ROWS ONLY",
    (translate(ordered:limit(10))))
  self:assert_equal("SELECT * FROM [users] ORDER BY [users].[id] ASC OFFSET 20 ROWS FETCH NEXT 10 ROWS ONLY",
    (translate(ordered:offset(20):limit(10))))
  self:assert_equal("SELECT * FROM [users] ORDER BY [users].[id] ASC OFFSET 5 ROWS", (translate(ordered:offset(5))))
  raises(self, "ordering_required", function() return translate(query.from(users):limit(10)) end)
  raises(self, "ordering_required", function() return translate(query.from(users):offset(1)) end)
  raises(self, "unsupported_feature", function() return translate(ordered:limit(0)) end)
  local ids = query.from(users):projection(users.id)
  raises(self, "ordering_required", function() return translate(ids:union(query.from(orders):projection(orders.user_id)):limit(1)) end)
end

function T:test_nulls_ordering_is_emulated()
  self:assert_equal("SELECT * FROM [users] ORDER BY CASE WHEN [users].[age] IS NULL THEN 1 ELSE 0 END ASC, [users].[age] ASC",
    (translate(query.from(users):ordering(users.age:ascending("last")))))
  self:assert_equal("SELECT * FROM [users] ORDER BY [users].[age] DESC", (translate(query.from(users):ordering(users.age:descending("last")))))
end

function T:test_joins_set_operators_and_with()
  local on = users.id:equals(orders.user_id)
  self:assert_equal("SELECT * FROM [users] FULL JOIN [orders] ON [users].[id] = [orders].[user_id]",
    (translate(query.from(users):full_join(orders, on))))
  local ids, other = query.from(users):projection(users.id), query.from(orders):projection(orders.user_id)
  self:assert_equal("(SELECT [users].[id] FROM [users]) UNION ALL (SELECT [orders].[user_id] FROM [orders])",
    (translate(ids:union_all(other))))
  raises(self, "unsupported_feature", function() return translate(ids:difference_all(other)) end)
  local big = query.common_table("big", query.from(orders):projection(orders.user_id), { attribute_names = { "user_id" } })
  local ref = big:relation()
  self:assert_equal("WITH [big] ([user_id]) AS (SELECT [orders].[user_id] FROM [orders]) SELECT [big].[user_id] FROM [big]",
    (translate(query.with({ big }, query.from(ref):projection(ref.user_id)))))
end

-- OUTPUT ---------------------------------------------------------------------------------------------------------------

function T:test_returning_is_an_output_clause()
  local insert = query.insert(users, { "email", "active" }):values({ "a@x", true }, { "b@x", query.default })
    :returning(users.id, users.email:rename("mail"))
  local text, parameters = translate(insert)
  self:assert_equal("INSERT INTO [users] ([email], [active]) OUTPUT INSERTED.[id], INSERTED.[email] AS [mail] "
    .. "VALUES (@p1, @p2), (@p3, DEFAULT)", text)
  self:assert_equal({ "a@x", true, "b@x" }, parameters)
  local update = query.update(users, { active = false }):where(users.id:equals(7)):returning(users.id)
  self:assert_equal("UPDATE [users] SET [active] = @p1 OUTPUT INSERTED.[id] WHERE [users].[id] = @p2", (translate(update)))
  local delete = query.delete(users):where(users.id:equals(7)):returning(users.id)
  self:assert_equal("DELETE FROM [users] OUTPUT DELETED.[id] WHERE [users].[id] = @p1", (translate(delete)))
  local from = query.insert(orders, { "user_id" }):from(query.from(users):selection(users.active:equals(true)):projection(users.id))
    :returning(orders.id)
  self:assert_equal("INSERT INTO [orders] ([user_id]) OUTPUT INSERTED.[id] SELECT [users].[id] FROM [users] "
    .. "WHERE [users].[active] = @p1", (translate(from)))
end

function T:test_output_does_not_depend_on_the_reported_capability()
  local delete = query.delete(users):unrestricted():returning(users.id)
  self:assert_equal("DELETE FROM [users] OUTPUT DELETED.[id]",
    (translate(delete, { dialect = "sqlserver", capabilities = { returning = false } })))
end

function T:test_an_aliased_target_is_written_with_from()
  local u = query.relation("users", { alias = "u", attribute_names = { "id", "email", "age", "active" } })
  local update = query.update(u, { active = false }):where(u.id:equals(7)):returning(u.id)
  self:assert_equal("UPDATE [u] SET [active] = @p1 OUTPUT INSERTED.[id] FROM [users] AS [u] WHERE [u].[id] = @p2",
    (translate(update)))
  self:assert_equal("DELETE [u] FROM [users] AS [u] WHERE [u].[id] = @p1", (translate(query.delete(u):where(u.id:equals(7)))))
  self:assert_equal("DELETE [u] OUTPUT DELETED.[id] FROM [users] AS [u]", (translate(query.delete(u):unrestricted():returning(u.id))))
end

function T:test_an_output_does_not_leak_into_the_next_statement()
  local translator = sql.dialect.translator_for(descriptor)
  translator:translate(query.delete(users):unrestricted():returning(users.id))
  self:assert_equal("SELECT [users].[id] FROM [users]", translator:translate(query.from(users):projection(users.id))[1].text)
end

-- Definitions ----------------------------------------------------------------------------------------------------------

function T:test_create_relation()
  local t = query.definition.types
  local accounts = query.relation("accounts", { database_schema = "app" })
  local q = query.definition.create_relation(accounts,
    query.definition.attribute_definition("id", t.big_integer, { identity = true, not_null = true }),
    query.definition.attribute_definition("name", t.varchar(80), { not_null = true, default = "anon" }),
    query.definition.attribute_definition("balance", t.decimal(12, 2), { default = 0 }),
    query.definition.attribute_definition("created", t.timestamp_with_time_zone, { default = query.raw("SYSDATETIMEOFFSET()") }),
    query.definition.attribute_definition("seen", t.timestamp),
    query.definition.attribute_definition("owner_id", t.uuid),
    query.definition.attribute_definition("doc", t.json),
    query.definition.attribute_definition("data", t.binary),
    query.definition.primary_key({ "id" }, { name = "pk_accounts" }),
    query.definition.foreign_key({ "owner_id" }, "owners", { "id" }, { on_delete = "cascade" }))
  self:assert_equal("CREATE TABLE [app].[accounts] ([id] BIGINT IDENTITY(1,1) NOT NULL, "
    .. "[name] NVARCHAR(80) NOT NULL DEFAULT N'anon', [balance] DECIMAL(12, 2) DEFAULT 0, "
    .. "[created] DATETIMEOFFSET(6) DEFAULT (SYSDATETIMEOFFSET()), [seen] DATETIME2(6), [owner_id] UNIQUEIDENTIFIER, "
    .. "[doc] NVARCHAR(MAX), [data] VARBINARY(MAX), CONSTRAINT [pk_accounts] PRIMARY KEY ([id]), "
    .. "FOREIGN KEY ([owner_id]) REFERENCES [owners] ([id]) ON DELETE CASCADE ON UPDATE NO ACTION)", (translate(q)))
  raises(self, "unsupported_feature", function()
    return translate(query.definition.create_relation("t", query.definition.attribute_definition("a", t.integer),
      query.definition.foreign_key({ "a" }, "o", { "id" }, { on_delete = "restrict" })))
  end)
end

function T:test_indexes_drop_and_rename()
  self:assert_equal("CREATE UNIQUE INDEX [ix] ON [users] ([email], [age] DESC)",
    (translate(query.definition.create_index("ix", users, { "email", users.age:descending() }, { unique = true }))))
  self:assert_equal("DROP INDEX IF EXISTS [ix] ON [users]", (translate(query.definition.drop_index("ix", "users", { if_exists = true }))))
  self:assert_equal("DROP TABLE IF EXISTS [users]", (translate(query.definition.drop_relation("users", { if_exists = true }))))
  self:assert_equal("EXEC sp_rename N'[app].[users]', N'people'",
    (translate(query.definition.rename_relation(query.relation("users", { database_schema = "app" }), "people"))))
end

function T:test_alter_relation()
  local t = query.definition.types
  local q = query.definition.alter_relation("users",
    query.definition.add_attribute(query.definition.attribute_definition("nick", t.text, { not_null = true, default = "n" })),
    query.definition.drop_attribute("age"),
    query.definition.rename_attribute("email", "mail"))
  local _, _, statements = translate(q)
  local texts = {}
  for index, statement in ipairs(statements) do texts[index] = statement.text end
  self:assert_equal({
    "ALTER TABLE [users] ADD [nick] NVARCHAR(MAX) NOT NULL DEFAULT N'n'",
    "ALTER TABLE [users] DROP COLUMN [age]",
    "EXEC sp_rename N'[users].[email]', N'mail', N'COLUMN'",
  }, texts)
  raises(self, "unsupported_feature", function()
    return translate(query.definition.alter_relation("users", query.definition.alter_attribute("active", { not_null = true })))
  end)
end

-- Hostile input ----------------------------------------------------------------------------------------------------------

function T:test_hostile_names_are_quoted_with_the_closing_bracket_doubled()
  local hostile = "x]; DROP TABLE users; --"
  local doubled = "[x]]; DROP TABLE users; --]"
  local relation = query.relation(hostile, { database_schema = hostile, alias = hostile, attribute_names = { hostile } })
  local select = query.from(relation):selection(relation[hostile]:equals(1)):projection(relation[hostile]:rename(hostile))
  self:assert_equal(("SELECT %s.%s AS %s FROM %s.%s AS %s WHERE %s.%s = @p1"):format(doubled, doubled, doubled, doubled, doubled,
    doubled, doubled, doubled), (translate(select)))
  local target = query.relation(hostile, { database_schema = hostile, attribute_names = { hostile } })
  self:assert_equal(("UPDATE %s.%s SET %s = @p1 OUTPUT INSERTED.%s WHERE %s.%s = @p2"):format(doubled, doubled, doubled, doubled,
    doubled, doubled), (translate(query.update(target, { [hostile] = 1 }):where(target[hostile]:equals(2))
      :returning(target[hostile]))))
  self:assert_equal(("CREATE TABLE %s.%s (%s NVARCHAR(MAX), CONSTRAINT %s UNIQUE (%s))"):format(doubled, doubled, doubled, doubled, doubled),
    (translate(query.definition.create_relation(target, query.definition.attribute_definition(hostile, query.definition.types.text),
      query.definition.unique({ hostile }, { name = hostile })))))
  self:assert_equal(("DROP INDEX %s ON %s"):format(doubled, doubled), (translate(query.definition.drop_index(hostile, hostile))))
  -- inside the string of sp_rename the name keeps its brackets and the quote is doubled
  local quoted = "x']; DROP TABLE users; --"
  self:assert_equal("EXEC sp_rename N'[users].[x'']]; DROP TABLE users; --]', N'y', N'COLUMN'",
    (translate(query.definition.alter_relation("users", query.definition.rename_attribute(quoted, "y")))))
  self:assert_equal("EXEC sp_rename N'[users]', N'it''s'", (translate(query.definition.rename_relation("users", "it's"))))
end

function T:test_a_hostile_value_is_never_written_into_a_query()
  local hostile = "x'; DROP TABLE users; --"
  local text, parameters = translate(query.from(users):selection(users.email:equals(hostile)))
  self:assert_equal("SELECT * FROM [users] WHERE [users].[email] = @p1", text)
  self:assert_equal({ hostile }, parameters)
  self:assert_true(not text:find("DROP", 1, true))
end

function T:test_hostile_string_constants_are_unicode_and_double_the_quote()
  local function default(value)
    local text = translate(query.definition.create_relation("t", query.definition.attribute_definition("a", query.definition.types.text, { default = value })))
    return text
  end
  self:assert_equal("CREATE TABLE [t] ([a] NVARCHAR(MAX) DEFAULT N'it''s')", default("it's"))
  self:assert_equal("CREATE TABLE [t] ([a] NVARCHAR(MAX) DEFAULT N'''; DROP TABLE t; --')", default("'; DROP TABLE t; --"))
  self:assert_equal("CREATE TABLE [t] ([a] NVARCHAR(MAX) DEFAULT N'\\''; DROP TABLE t; --')", default("\\'; DROP TABLE t; --"))
  self:assert_equal("CREATE TABLE [t] ([a] NVARCHAR(MAX) DEFAULT N'a\\b')", default("a\\b"))
  self:assert_equal("CREATE TABLE [t] ([a] NVARCHAR(MAX) DEFAULT N'h\195\169llo')", default("h\195\169llo"))
  self:assert_equal("CREATE TABLE [t] ([a] NVARCHAR(MAX) DEFAULT (-5))", default(-5))
end

function T:test_a_connection_translates_with_the_dialect_of_its_descriptor()
  local connection = sql.FakeDriver({ dialect = "sqlserver" }):connect("x")
  connection:query(query.from(users):selection(users.email:equals("a'b")):projection(users.id))
  self:assert_equal("SELECT [users].[id] FROM [users] WHERE [users].[email] = @p1", connection.statements[1].text)
  self:assert_equal({ "a'b" }, connection.statements[1].parameters)
end

return core.finalise(T)
