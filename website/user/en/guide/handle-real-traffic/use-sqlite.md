---
description: Use SQLite with hecate.sqlite - open a file or an in-memory database from a URL, bind parameters, run transactions with savepoints, bound a result, know which error you got, and understand what runs where (one thread per connection, the reactor never blocks).
order: 13
---

# Use SQLite

*The bookshelf needs a database that is a single file, or lives in memory for tests. How do I open one and what differs from a server database?*

`hecate.sqlite` is the driver of SQLite for [`hecate.sql`](use-sql.md). It implements the same interfaces
(`Driver`, `Connection`, `Statement`) over the Rust library `rusqlite`, which compiles SQLite into a native module, so
the transactions, the placeholders and the error classes of `hecate.sql` work with it unchanged. Extension loading is
compiled out and a double-quoted token is always an identifier, never a string.

SQLite runs in your process, but not on your thread: each connection has a thread of its own, which owns the database
and wakes the reactor when a result is ready. A call suspends the computation that made it and never blocks the reactor
for long, so a long query does not stop the other requests. The thread hop costs about 40 microseconds, so a short read
(a read-only `SELECT`, `VALUES` or `WITH` that returns at most 256 rows) runs on your thread instead, bounded to about a
quarter of a millisecond and never waiting for a lock; if it cannot finish within that, the connection's thread runs it again.
That gives about 140 000 point queries per second on one connection (13 000 when every call goes to the thread). Writes and
`BEGIN`, `PRAGMA`, `ATTACH` always go to the thread. **The reactor is held for about 0.3 ms per short read**, with rare stalls
of about 15 ms measured after a very large result was freed; a read on a file database may also wait for the disk: open it with
`inline = false` to send every call to the connection's thread. The module needs a Rust toolchain to build
(`lua tools/run.lua build-native sqlite`).

## Open a database

`sqlite.connect(target)` takes a URL or a table and returns a connection (a `<close>` value); it suspends until the
database is open, so call it inside the reactor. `sqlite://:memory:` is a private in-memory database;
`sqlite:///path/to.db?readonly=true` is a file. Options: `busy_timeout` (5000 ms), `foreign_keys` (on by default),
`journal_mode` (`wal` by default for a file), `max_rows` (a call that would return more rows fails, the connection
stays usable) and `statement_cache_size` (100 prepared statements per connection, 0 for none) and `inline` (short reads on your thread, true by default).

<!-- example: packages/sqlite/examples/hecate.sqlite.connect.lua -->
```lua
-- Open an in-memory database, create a table, insert with named
-- parameters and read the rows back. Opening suspends the computation,
-- not the reactor: the database lives on a thread of its own.
local reactor = require("hecate.reactor")
local sqlite = require("hecate.sqlite")

reactor.run(function()
  local connection <close> = sqlite.connect("sqlite://:memory:")
  connection:execute("CREATE TABLE books (id INTEGER PRIMARY KEY, title TEXT NOT NULL)")
  connection:execute("INSERT INTO books (title) VALUES (:title)", { title = "Dune" })
  local result = connection:query("SELECT id, title FROM books")
  for row in result:rows() do
    print(row.id, row.title)
  end
  -- Prints: 1	Dune
end)
```

Write `?` or `:name` and pass the values apart: they never become SQL. A string that is valid UTF-8 is always bound as text
(a NUL included); only a string that is not valid UTF-8 is bound as a blob. `connection:prepare(text)` gives a `Statement` you run many times. `result:columns()` gives each column's `name` and its
declared `type` as written in the `CREATE TABLE` (`VARCHAR(20)`, `DATETIME`); an expression or an aggregate has none.

## Dates, decimals and UUIDs

SQLite has no such types. `sql.Date`, `sql.Timestamp` (offset 0), `sql.Decimal` and `sql.Uuid` are bound as text, and read
back as text, or as a number from a `NUMERIC` column; the [ORM](use-orm.md) reads them as the declared type. A decimal of
more than 15 significant digits is refused, because a `NUMERIC` column would round it; bind a string to keep it as text.
There are no arrays. A boolean is stored and read back as 0 or 1; the ORM reads it as a boolean when the attribute
declares `types.boolean`.

## Transactions and errors

A transaction commits when its function returns and rolls back when it raises; a nested one is a savepoint. Only the
`serializable` isolation level exists, and `read_only` is not supported. Constraint failures raise
`IntegrityViolationError` (`context.kind` is `unique`, `foreign_key`, `not_null` or `check`), a busy or locked database
raises `SerializationFailureError` (retry the transaction), a bad statement raises `SyntaxError`. The messages name
tables and columns, but SQLite may quote a fragment of the statement in them: write no secret into the
text of a statement. A few also quote a parameter SQLite could not use (`bad JSON path`, a full-text search expression,
the file of `ATTACH`).

<!-- example: packages/sqlite/examples/hecate.sqlite.Connection.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back
-- when it raises; a unique violation is an IntegrityViolationError.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

reactor.run(function()
  local connection <close> = sqlite.connect("sqlite://:memory:")
  connection:execute("CREATE TABLE books (isbn TEXT PRIMARY KEY)")
  connection:transaction(function()
    connection:execute("INSERT INTO books VALUES (?)", { "978-0" })
  end)
  local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES (?)", { "978-0" })
  ---@cast err any
  print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
  -- Prints: false	true	unique
end)
```

## See the statements

At severity `debug`, the log holds every statement of a connection (`sql.query`), with its duration and never its parameters.
The option `instrumentation` of `connect` takes a `sql.Instrumentation` of yours, for example to change the one second from which a statement is reported as slow (`sql.slow_query`, with its text only at
severity `debug`),
or `false` for none; `logger` chooses where the records go.

## Deadlines and cancellation

A call that is cancelled, or whose deadline expires (`reactor.deadline`), interrupts the running statement with
`sqlite3_interrupt` instead of letting it run to its end, and closes the connection; SQLite rolls back the transaction
the statement belonged to. Closing a connection never waits.

So the database may still be closing when `close` returns. In `wal` mode (the default for a file), opening the same file
again at once, after its last connection closed, can raise `ConnectionError` (`database is locked`) if `busy_timeout` is
short. Keep the default of 5000 ms, or retry the open.

## Trust the path

`path` is handed to SQLite as it is: `file:` URIs are honoured, and `ATTACH DATABASE` opens or creates any file the process can
write. Do not build either from user input. `max_rows` counts rows, not bytes, and is unbounded unless you set it.

## Next

The [pool](use-sql.md) works with `sqlite.Driver()` like with any driver. Beware that an in-memory database is private to
its connection: use a file, or a single connection, for tests that share data.
