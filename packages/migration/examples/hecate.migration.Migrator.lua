-- A migrator applies the pending migrations in order, each in a
-- transaction with its record, and rolls the last ones back.
-- The fake driver stands in for a real one: it records what it is sent.
local sql = require("hecate.sql")
local migration = require("hecate.migration")

local driver = sql.FakeDriver({ dialect = "postgresql" })
driver:respond('SELECT "hecate_migrations"', sql.ResultSet({
  columns = { { name = "id" }, { name = "migration_name" }, { name = "checksum" }, { name = "applied_at" } },
  rows = {},
}))
local connection = driver:connect("fake://")

local migrator = migration.Migrator({
  connection = connection,
  migrations = {
    migration.from_source("1_create_books.lua", [[
return {
  up = function(context) context:execute("CREATE TABLE books (id INTEGER)") end,
  down = function(context) context:execute("DROP TABLE books") end,
}
]]),
  },
})

print(table.concat(migrator:apply(), ","))
-- Prints: 1
