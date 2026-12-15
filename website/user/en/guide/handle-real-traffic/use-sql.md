---
description: Talk to a SQL database through hecate.sql - connect from a URL, use one pool for many requests, run a transaction with savepoints, pass parameters safely, know which error you got, and test against a database without leaving rows behind.
order: 11
---

# Use SQL

*The bookshelf must keep its books in a database. How do I talk to one without tying my code to a single product, and what keeps a half-finished change from reaching the data?*

`hecate.sql` is the layer between your code and a database **driver** (`hecate.postgresql`, `hecate.sqlite`, `hecate.mysql`).
It defines what every driver offers (connection, statement, transaction, result set), and adds what no driver should
rewrite: a pool, transactions with savepoints, one error hierarchy, one placeholder syntax and instrumentation. Your code
depends on `hecate.sql`; the driver is chosen by the URL. Every call *suspends* the running coroutine while it waits.

## Name the database with a URL

A connection URL names the driver, the server and the database. `redact_url` hides the password, so a URL can be logged.

<!-- example: packages/sql/examples/hecate.sql.parse_url.lua -->
```lua
-- A connection URL names the driver; `redact_url` hides the password so the URL can be logged.
local sql = require("hecate.sql")

local url = "postgresql://app:s3cret@db.example.org:5433/bookshelf"
print(sql.parse_url(url).host)
-- Prints: db.example.org
print(sql.redact_url(url))
-- Prints: postgresql://app:***@db.example.org:5433/bookshelf
```

## Pass parameters, never build text

Write `$1`, `$2` (by position) or `:title` (by name) in a statement, and give the values separately. You use one style in
a statement, never both. The driver translates the placeholders to its own style and sends the values apart from the text,
so a value can never become SQL. SQL `NULL` is `sql.NULL`, because Lua's `nil` cannot sit in a list.

## Share connections with a pool

A connection serves one task at a time. A `sql.Pool` lends connections and takes them back: `pool:with(function(connection)
... end)` acquires one, runs the function, and gives the connection back whatever happens. If no connection is free before
the acquire deadline, the call fails with `PoolTimeoutError` instead of waiting for ever. The pool checks a connection's
health before lending it, retires it after its maximum lifetime or idle time, resets its session when it returns, and
discards one that failed for a reason other than a database error (a cancelled call may have left an answer unread).
`pool:stats()` counts the idle, lent and waiting ones.

## Run a transaction

`sql.transaction(connection, fn)` sends `BEGIN`, runs `fn`, then `COMMIT` if it returns and `ROLLBACK` if it raises (the
error is raised again). A transaction inside another is a **savepoint**: its failure undoes only its own part. Options give
the isolation level (`read committed`, `repeatable read`, `serializable`) and `read_only`, on the outermost transaction.

<!-- example: packages/sql/examples/hecate.sql.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back when it fails; a nested one is a savepoint.
-- The fake driver stands in for a real one (`hecate.postgresql`, `hecate.sqlite`, ...): it records what it is sent.
local sql = require("hecate.sql")

local connection = sql.FakeDriver():connect("fake://")

sql.transaction(connection, function(tx)
  connection:execute("INSERT INTO books (title) VALUES ($1)", { "Dune" })
  local ok = pcall(sql.transaction, connection, function()
    connection:execute("INSERT INTO books (title) VALUES ($1)", { "Dune" })
    error("duplicate title", 0)
  end)
  print(ok)
  -- Prints: false
end)

local sent = {}
for _, statement in ipairs(connection.statements) do sent[#sent + 1] = statement.text end
print(table.concat(sent, "; "))
-- Prints: BEGIN; INSERT INTO books (title) VALUES ($1); SAVEPOINT hecate_sp_2; INSERT INTO books (title) VALUES ($1); ROLLBACK TO SAVEPOINT hecate_sp_2; RELEASE SAVEPOINT hecate_sp_2; COMMIT
```

The depth is kept per connection, so two tasks must not share a connection inside a transaction: the pool lends it to one
at a time.

## Know which error you got

Every failure is a `DatabaseError`, and the SQLSTATE code of the server picks the subclass: `IntegrityViolationError`
(unique, foreign key, not null), `SerializationFailureError` and `DeadlockDetectedError` (retry the transaction),
`SyntaxError`, `ConnectionError`, `PoolTimeoutError`, `TransactionError`. Catch the class you can act on and let the others
go up. An error message never contains a parameter value.

## Watch what runs

`sql.Instrumentation` records each statement as a debug event, warns when one exceeds a threshold, keeps counters, and calls
a hook you give it. It logs the text of a statement and its duration, **never the parameters**.

## Test without leaving rows behind

`sql.fixture.transactional(case, { connect = ... })` opens a transaction before each test and rolls it back after it, so a
test sees a clean database and leaves it clean; the code under test uses savepoints. When test workers run in parallel on
one database, `worker_schema` gives each worker its own schema. `sql.FakeDriver` answers scripted results and records every
statement and its parameters, for tests that need no server; `sql.conformance.add` is the suite every driver must pass.

## What is not here yet

The translators from the `hecate.query` expression tree to each dialect, and `connection:execute(expression)`, come with
the `query` package.
