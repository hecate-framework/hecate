local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local migration = require("hecate.migration")
local T = test.Case("MigrationMigratorTest")

local function texts(connection)
  local out = {}
  for _, s in ipairs(connection.statements) do out[#out + 1] = s.text end
  return out
end

local function joined(connection) return table.concat(texts(connection), "\n") end

local HEAD = "local core = require('hecate.core'); local migration = require('hecate.migration'); "
  .. "local C = core.class('C', migration.Migration); "
local function class_source(methods) return HEAD .. methods .. " return core.finalise(C)" end
local function source(body)
  return class_source("function C:up(m) m:execute('" .. body .. "') end function C:down(m) m:execute('UNDO " .. body .. "') end")
end

local function setup(dialect, applied_rows)
  local driver = sql.FakeDriver({ dialect = dialect or "postgresql" })
  driver:respond('SELECT "hecate_migrations"', sql.ResultSet({ columns = { { name = "id" }, { name = "name" }, { name = "checksum" }, { name = "applied_at" } },
    rows = applied_rows or {} }))
  return driver, driver:connect("x")
end

local function m(id, name, body) return migration.from_source(id .. "_" .. name .. ".lua", source(body)) end

function T:test_sha256_matches_the_known_vectors()
  self:assert_equal("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", migration.checksum(""))
  self:assert_equal("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", migration.checksum("abc"))
end

function T:test_a_file_name_and_a_source_make_a_migration()
  local one = m("20261220000001", "create_users", "A")
  self:assert_equal("create_users", one.name)
  self:assert_equal(migration.checksum(source("A")), one.checksum)
  local err = self:assert_error(function() migration.from_source("bad.lua", "return {}") end)
  self:assert_equal("invalid_file_name", err.context.reason)
  err = self:assert_error(function() migration.from_source("1_x.lua", "return 3") end)
  self:assert_equal("invalid_source", err.context.reason)
end

function T:test_a_migration_is_an_instance_of_a_subclass_of_migration()
  local one = m("1", "first", "A")
  self:assert_true(core.is_instance_of(one, migration.Migration))
  self:assert_true(one:is_reversible())
  local _, connection = setup()
  local up_only = migration.from_source("2_up_only.lua", class_source("function C:up() end"))
  self:assert_true(not up_only:is_reversible())
  local err = self:assert_error(function() up_only:down(migration.Context(connection)) end)
  self:assert_equal("irreversible", err.context.reason)
end

function T:test_a_file_named_by_its_identifier_only_has_an_empty_name()
  local loaded = migration.from_source("20261220000002.lua", class_source("function C:up(context) end"))
  self:assert_equal("20261220000002", loaded.id)
  self:assert_equal("", loaded.name)
  local err = self:assert_error(function() migration.from_source("20261220000002_.lua", "return {}") end)
  self:assert_equal("invalid_file_name", err.context.reason)
end

function T:test_a_class_without_up_is_refused()
  local err = self:assert_error(function() migration.from_source("1_x.lua", class_source("")) end)
  self:assert_equal("invalid_migration", err.context.reason)
end

function T:test_a_file_must_return_a_subclass_of_migration()
  local err = self:assert_error(function()
    migration.from_source("1_x.lua", "return { up = function() end }")
  end)
  self:assert_equal("invalid_source", err.context.reason)
end

function T:test_apply_runs_pending_migrations_in_order_in_transactions_and_records_them()
  local driver, connection = setup()
  local migrator = migration.Migrator({ connection = connection, now = function() return "2026-12-21 03:00:00" end,
    migrations = { m("2", "second", "B"), m("1", "first", "A") } })
  self:assert_equal({ "1", "2" }, migrator:apply())
  local log = joined(connection)
  local a, b = log:find("\nA\n", 1, true), log:find("\nB\n", 1, true)
  self:assert_true(a and b and a < b)
  self:assert_true(log:find("BEGIN", 1, true) ~= nil)
  self:assert_true(log:find('INSERT INTO "hecate_migrations"', 1, true) ~= nil)
  local inserted
  for _, statement in ipairs(connection.statements) do
    if statement.text:find("INSERT INTO", 1, true) then inserted = statement.parameters[4] end
  end
  self:assert_equal("2026-12-21 03:00:00", inserted)
end

function T:test_mysql_runs_without_a_transaction()
  local _, connection = setup("mysql")
  local migrator = migration.Migrator({ connection = connection, migrations = { m("1", "first", "A") } })
  migrator:apply()
  self:assert_true(joined(connection):find("BEGIN", 1, true) == nil)
end

function T:test_an_applied_migration_is_not_run_again()
  local one = m("1", "first", "A")
  local _, connection = setup("postgresql", { { "1", "first", one.checksum, "T" } })
  local migrator = migration.Migrator({ connection = connection, migrations = { one } })
  self:assert_equal({}, migrator:apply())
  self:assert_equal("applied", migrator:status()[1].state)
end

function T:test_an_edited_applied_migration_is_refused()
  local _, connection = setup("postgresql", { { "1", "first", "0000", "T" } })
  local migrator = migration.Migrator({ connection = connection, migrations = { m("1", "first", "A") } })
  self:assert_equal("changed", migrator:status()[1].state)
  local err = self:assert_error(function() migrator:apply() end)
  self:assert_equal("checksum_mismatch", err.context.reason)
end

function T:test_a_missing_file_is_refused()
  local two = m("2", "second", "B")
  local _, connection = setup("postgresql", { { "2", "second", two.checksum, "T" }, { "3", "gone", "x", "T" } })
  local err = self:assert_error(function() migration.Migrator({ connection = connection, migrations = { two } }):apply() end)
  self:assert_equal("missing_migration", err.context.reason)
end

function T:test_an_older_pending_migration_is_applied_with_a_warning()
  local warnings = {}
  local logger = { log = function(_, severity, message, fields) warnings[#warnings + 1] = { severity, message, fields } end }
  local two = m("2", "second", "B")
  local _, connection = setup("postgresql", { { "2", "second", two.checksum, "T" } })
  local migrator = migration.Migrator({ connection = connection, logger = logger, migrations = { two, m("1", "old", "A") } })
  self:assert_equal({ "1" }, migrator:apply())
  self:assert_true(joined(connection):find("\nA\n", 1, true) ~= nil)
  self:assert_equal(1, #warnings)
  self:assert_equal("warning", warnings[1][1])
  self:assert_equal("1", warnings[1][3].id)
  self:assert_equal("2", warnings[1][3].latest_applied)
end

function T:test_a_failing_migration_stops_the_run_and_names_it()
  local _, connection = setup()
  local bad = migration.from_source("2_bad.lua", class_source("function C:up() error('boom') end"))
  local migrator = migration.Migrator({ connection = connection, migrations = { m("1", "first", "A"), bad, m("3", "third", "C") } })
  local err = self:assert_error(function() migrator:apply() end)
  self:assert_equal("failed", err.context.reason)
  self:assert_equal("2", err.context.id)
  self:assert_true(joined(connection):find("\nC\n", 1, true) == nil)
  self:assert_true(joined(connection):find("ROLLBACK", 1, true) ~= nil)
end

function T:test_a_failure_without_transactional_ddl_reports_what_was_applied_and_records_nothing()
  local _, connection = setup("mysql")
  local bad = migration.from_source("1_bad.lua",
    class_source("function C:up(m) m:execute('STEP ONE'); m:execute('STEP TWO'); error('boom') end"))
  local migrator = migration.Migrator({ connection = connection, migrations = { bad } })
  local err = self:assert_error(function() migrator:apply() end)
  self:assert_equal("failed", err.context.reason)
  self:assert_equal({ "STEP ONE", "STEP TWO" }, err.context.applied_statements)
  self:assert_true(joined(connection):find("INSERT INTO", 1, true) == nil)
end

function T:test_rollback_runs_down_newest_first_and_forgets_the_record()
  local one, two = m("1", "first", "A"), m("2", "second", "B")
  local _, connection = setup("postgresql", { { "1", "first", one.checksum, "T" }, { "2", "second", two.checksum, "T" } })
  local migrator = migration.Migrator({ connection = connection, migrations = { one, two } })
  self:assert_equal({ "2", "1" }, migrator:rollback({ steps = 2 }))
  local log = joined(connection)
  self:assert_true(log:find("UNDO B", 1, true) < log:find("UNDO A", 1, true))
  self:assert_true(log:find('DELETE FROM "hecate_migrations"', 1, true) ~= nil)
end

function T:test_a_migration_without_down_is_irreversible()
  local one = migration.from_source("1_first.lua", class_source("function C:up() end"))
  local _, connection = setup("postgresql", { { "1", "first", one.checksum, "T" } })
  local err = self:assert_error(function() migration.Migrator({ connection = connection, migrations = { one } }):rollback() end)
  self:assert_equal("irreversible", err.context.reason)
end

function T:test_duplicate_identifiers_and_unknown_targets_are_refused()
  local _, connection = setup()
  local err = self:assert_error(function()
    migration.Migrator({ connection = connection, migrations = { m("1", "a", "A"), m("1", "b", "B") } })
  end)
  self:assert_equal("duplicate_id", err.context.reason)
  local migrator = migration.Migrator({ connection = connection, migrations = { m("1", "a", "A") } })
  err = self:assert_error(function() migrator:apply({ to = "9" }) end)
  self:assert_equal("unknown_target", err.context.reason)
end

function T:test_the_relation_is_created_when_it_is_missing()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  local calls = 0
  driver:respond('SELECT "hecate_migrations"', function()
    calls = calls + 1
    if calls == 1 then return core.Error("no relation") end
    return sql.ResultSet({ columns = {}, rows = {} })
  end)
  local connection = driver:connect("x")
  migration.Migrator({ connection = connection, migrations = {} }):status()
  self:assert_true(joined(connection):find('CREATE TABLE "hecate_migrations"', 1, true) ~= nil)
end

function T:test_apply_to_never_goes_past_the_target()
  local one, two = m("1", "first", "A"), m("2", "second", "B")
  local _, connection = setup("postgresql", { { "1", "first", one.checksum, "T" }, { "2", "second", two.checksum, "T" } })
  local migrator = migration.Migrator({ connection = connection, migrations = { one, two, m("3", "third", "C") } })
  self:assert_equal({}, migrator:apply({ to = "2" }))
  self:assert_equal({}, migrator:apply({ to = "1" }))
  self:assert_true(joined(connection):find("\nC\n", 1, true) == nil)
end

function T:test_identifiers_are_ordered_as_numbers_even_with_leading_zeros()
  local _, connection = setup()
  local migrator = migration.Migrator({ connection = connection,
    migrations = { m("010", "ten", "C"), m("2", "two", "B"), m("001", "one", "A") } })
  self:assert_equal({ "001", "2", "010" }, migrator:apply())
end

function T:test_the_checksum_ignores_the_line_endings_of_the_checkout()
  local text = source("A") .. "\n-- end\n"
  local unix = migration.from_source("1_a.lua", text)
  local windows = migration.from_source("1_a.lua", (text:gsub("\n", "\r\n")))
  self:assert_equal(unix.checksum, windows.checksum)
  self:assert_equal(migration.checksum(text), unix.checksum)
end

function T:test_the_transaction_follows_the_capability_of_the_descriptor()
  for _, transactional in ipairs({ true, false }) do
    local _, connection = setup()
    connection.descriptor = function()
      return { dialect = "postgresql", version = "0", capabilities = { transactional_ddl = transactional } }
    end
    migration.Migrator({ connection = connection, migrations = { m("1", "first", "A") } }):apply()
    self:assert_equal(transactional, joined(connection):find("BEGIN", 1, true) ~= nil)
  end
end

return T
