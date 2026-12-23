---
description: Change a database schema safely with hecate.migration - write reversible migration files, apply them in order, roll them back, and be told when an applied file was edited.
order: 12
---

# Migrate the schema

*The bookshelf's table changes every week. How do I change the schema on every machine the same way, and undo a change that went wrong?*

`hecate.migration` keeps the schema in versioned files. A migration is a Lua file named `<id>_<name>.lua` that returns
an `up` function (the change) and a `down` function (how to undo it). The runner remembers what it applied in a relation
of the database itself, `hecate_migrations`, with the SHA-256 of each file.

## Write a migration

`from_source(file_name, source)` makes a migration from the text of a file. The identifier is the part of the file name
before the first underscore: it orders the migrations, so a timestamp works well. `up` and `down` receive a context whose
`execute` takes text or an expression tree of `hecate.query`, so the same file can serve every dialect.

<!-- example: packages/migration/examples/hecate.migration.from_source.lua -->
```lua
-- A migration file returns `up` and `down`; its checksum is the SHA-256
-- of the text, so an edited file is detected once it was applied.
local migration = require("hecate.migration")

local file = migration.from_source("20261220000001_create_books.lua", [[
return {
  up = function(context) context:execute("CREATE TABLE books (id INTEGER)") end,
  down = function(context) context:execute("DROP TABLE books") end,
}
]])
print(file.id, file.name)
-- Prints: 20261220000001	create_books
print(#file.checksum)
-- Prints: 64
```

## Apply and roll back

A `Migrator` takes a connection and the migrations. `status()` lists what is applied and what is pending, `apply{ to? }`
runs the pending ones in order and returns their identifiers, `rollback{ steps? }` undoes the last ones with their `down`.
Each migration runs in one transaction together with its record, when the dialect has transactional DDL (PostgreSQL,
SQLite and SQL Server do; MySQL and MariaDB do not, and the runner then runs without a transaction).

<!-- example: packages/migration/examples/hecate.migration.Migrator.lua -->
```lua
-- A migrator applies the pending migrations in order, each in a
-- transaction with its record, and rolls the last ones back.
-- The fake driver stands in for a real one: it records what it is sent.
local sql = require("hecate.sql")
local migration = require("hecate.migration")

local driver = sql.FakeDriver({ dialect = "postgresql" })
driver:respond('SELECT "hecate_migrations"', sql.ResultSet({
  columns = { { name = "id" }, { name = "name" }, { name = "checksum" }, { name = "applied_at" } },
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
```

## What the runner refuses, and what it only warns about

The runner stops with a `MigrationError` whose `context.reason` says why, instead of guessing:

- `checksum_mismatch`: an applied file was edited. Write a new migration instead.
- `missing_migration`: an applied migration has no file any more.
- `irreversible`: a rollback reached a migration without `down`.
- `failed`: a migration raised. Where the dialect has no transactional DDL (MySQL, MariaDB), what ran before the failure stays in the database and the migration is not recorded: `context.applied_statements` lists the statements already applied.

Reading the `migrations/` directory and the `hecate migrate` commands belong to the command line (`hecate.cli`), not to this
package: `hecate.migration` runs on the connection it is given.

A pending migration older than one already applied happens when two developers add migrations in parallel. It is applied, in
order, and the runner logs a warning (`logger` option, default `log.default()`): refusing it would break the second developer's
environment for a migration that runs fine.
