---
description: Use SQLite with hecate.sqlite - open a file or an in-memory database from a URL, bind parameters, run transactions with savepoints, know which error you got, and understand that calls block until the thread-pool execution lands.
order: 13
---

# Use SQLite

*The bookshelf needs a database that is a single file, or lives in memory for tests. How do I open one and what differs from a server database?*

`hecate.sqlite` is the driver of SQLite for [`hecate.sql`](use-sql.md). It implements the same interfaces
(`Driver`, `Connection`, `Statement`) over a C binding to the vendored SQLite amalgamation, so the transactions, the
placeholders and the error classes of `hecate.sql` work with it unchanged. Extension loading is compiled out.

> **Status.** Calls are synchronous for now: a call blocks the calling thread until SQLite returns. Running them on the
> libuv thread pool waits for [OQ-182](../../../../../docs/open-questions.md); the API will not change.

## Open a database

`sqlite.connect(target)` takes a URL or a table and returns a connection (a `<close>` value). `sqlite://:memory:` is a private
in-memory database; `sqlite:///path/to.db?readonly=true` is a file. Options: `busy_timeout` (5000 ms), `foreign_keys`
(on by default) and `journal_mode` (`wal` by default for a file).

<!-- example: packages/sqlite/examples/hecate.sqlite.connect.lua -->
```lua
-- Open an in-memory database, create a table, insert with named
-- parameters and read the rows back.
local sqlite = require("hecate.sqlite")

local connection <close> = sqlite.connect("sqlite://:memory:")
connection:execute("CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
connection:execute("INSERT INTO books (title) VALUES (:title)", { title = "Dune" })
local result = connection:query("SELECT id, title FROM books")
for row in result:rows() do
  print(row.id, row.title)
end
-- Prints: 1	Dune
```

Write `$1` or `:name` and pass the values apart: they never become SQL. `connection:prepare(text)` gives a `Statement` you run many times.

## Transactions and errors

A transaction commits when its function returns and rolls back when it raises; a nested one is a savepoint. Only the
`serializable` isolation level exists, and `read_only` is not supported. Constraint failures raise
`IntegrityViolationError` (`context.kind` is `unique`, `foreign_key`, `not_null` or `check`), a busy or locked database
raises `SerializationFailureError` (retry the transaction), a bad statement raises `SyntaxError`.

<!-- example: packages/sqlite/examples/hecate.sqlite.Connection.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back
-- when it raises; a unique violation is an IntegrityViolationError.
local core = require("hecate.core")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

local connection <close> = sqlite.connect("sqlite://:memory:")
connection:execute("CREATE TABLE books (isbn TEXT PRIMARY KEY)")
connection:transaction(function()
  connection:execute("INSERT INTO books VALUES ($1)", { "978-0" })
end)
local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES ($1)", { "978-0" })
---@cast err any
print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
-- Prints: false	true	unique
```

## Next

The [pool](use-sql.md) works with `sqlite.Driver()` like with any driver. Beware that an in-memory database is private to
its connection: use a file, or a single connection, for tests that share data.
