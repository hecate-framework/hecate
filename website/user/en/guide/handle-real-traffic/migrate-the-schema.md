---
description: Change a database schema safely with hecate.migration - write reversible migration files, apply them in order, roll them back, and be told when an applied file was edited.
order: 16
---

# Migrate the schema

*The bookshelf's table changes every week. How do I change the schema on every machine the same way, and undo a change that went wrong?*

`hecate.migration` keeps the schema in versioned files. A migration is a class that extends `hecate.migration.Migration`, written in a Lua file named `<id>_<name>.lua` that returns
it. The class overrides `up` (the change) and, when the change can be undone, `down`. The runner remembers what it applied in a relation
of the database itself, `hecate_migrations`, with the SHA-256 of each file
(line endings read as `\n`, so a Windows checkout gives the same checksum).

## Write a migration

`from_source(file_name, source)` evaluates the text of a file, checks that it returns a class that extends `Migration`, and
instantiates it. The identifier is the part of the file name before the first underscore: it orders the migrations, so a
timestamp works well. `up` and `down` receive a context whose `execute` takes text or an expression tree of
`hecate.query`, so the same file can serve every dialect. A class that does not override `up` is refused
(`invalid_migration`); one that does not override `down` is not reversible (`is_reversible()`), and a rollback of it stops with
`irreversible`. Because a migration is a class, a project can write its own base class, extending `Migration`, to share helpers.

<!-- example: packages/migration/examples/hecate.migration.from_source.lua -->
```lua
-- A migration is a class that extends `Migration`; its file returns the
-- class. The checksum is the SHA-256 of the text, so an edited file is
-- detected once it was applied.
local migration = require("hecate.migration")

local file = migration.from_source("20261220000001_create_books.lua", [[
local core = require("hecate.core")
local migration = require("hecate.migration")

local CreateBooks = core.class("CreateBooks", migration.Migration)

function CreateBooks:up(context) context:execute("CREATE TABLE books (id INTEGER)") end
function CreateBooks:down(context) context:execute("DROP TABLE books") end

return core.finalise(CreateBooks)
]])
print(file.id, file.name)
-- Prints: 20261220000001	create_books
print(#file.checksum, file:is_reversible())
-- Prints: 64	true
```

`query.definition` has `add_constraint` and `drop_constraint`, inside `alter_relation`, for PostgreSQL, MySQL, MariaDB and
SQL Server. SQLite cannot add or drop the constraints of an existing relation, and a migration that asks for it is refused:
create the relation again with the constraints wanted, copy the tuples, drop the old relation and rename the new one.
`drop_constraint` takes the name that the database knows: MySQL and MariaDB name every primary key `PRIMARY`.

## Apply and roll back

A `Migrator` takes a connection and the migrations. `status()` lists what is applied and what is pending, `apply{ to? }`
runs the pending ones in order, none after `to`, and returns their identifiers, `rollback{ steps? }` undoes the applied ones
with the highest identifiers, with their `down`.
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
local core = require("hecate.core")
local migration = require("hecate.migration")

local CreateBooks = core.class("CreateBooks", migration.Migration)

function CreateBooks:up(context) context:execute("CREATE TABLE books (id INTEGER)") end
function CreateBooks:down(context) context:execute("DROP TABLE books") end

return core.finalise(CreateBooks)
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

### Recover from a failure on MySQL or MariaDB

The statements that ran before the failure are the first ones of the migration; `hecate migrate` says how many, and
`hecate migrate --json` lists them in `applied_statements`. Running the migration again as it is would fail on what already
exists, so:

1. Undo by hand what those statements did (drop the relation or the attribute they created, for example).
2. Correct the cause of the failure in the migration file.
3. Run `hecate migrate` again.

After a failed rollback the migration is still recorded as applied: redo by hand what the statements of `down` had undone,
correct `down`, then roll back again.

Reading the `migrations/` directory and the `hecate migrate` commands belong to the command line (`hecate.cli`), not to this
package: `hecate.migration` runs on the connection it is given. From a project, `hecate migrate new [<name>]` creates a file,
`hecate migrate` applies the pending ones, `hecate migrate status` shows where each stands and `hecate migrate rollback`
undoes the latest; they are listed in [The `hecate` command](../../reference/cli.md#database-migrations). When a migration
fails, the command exits with `1` and tells what it applied and why it stopped, for example `applied 1, 2; 3 failed: ...`,
with the advice that fits the `reason` above. A `cause:` line names the error the migration raised by its class and codes
(`hecate.sql.SyntaxError (SQLSTATE 42601)`), or by its line in the file; its message is left out, since a database can quote a
value there. `hecate migrate rollback` asks for no confirmation: it prints the database it
acts on, with the password masked, and then runs.

A pending migration older than one already applied happens when two developers add migrations in parallel. It is applied, in
order, and the runner logs a warning (`logger` option, default `log.default()`): refusing it would break the second developer's
environment for a migration that runs fine.

Nothing locks the database between two runs: apply migrations from one place, once per deployment, not from every instance
of the application as it starts.
