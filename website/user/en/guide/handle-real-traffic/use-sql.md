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
Percent-encode `/`, `?`, `#` and `@` inside a password: `parse_url` refuses a URL where one of them is left as it is.

<!-- example: packages/sql/examples/hecate.sql.parse_url.lua -->
```lua
-- A connection URL names the driver;
-- `redact_url` hides the password so the URL can be logged.
local sql = require("hecate.sql")

local url = "postgresql://app:s3cret@db.example.org:5433/bookshelf"
print(sql.parse_url(url).host)
-- Prints: db.example.org
print(sql.redact_url(url))
-- Prints: postgresql://app:***@db.example.org:5433/bookshelf
```

## Pass parameters, never build text

Write `?` (by position, as in `query.raw`) or `:title` (by name) in a statement, and give the values separately. You use
one style in a statement, never both. To repeat a value with `?`, pass it once per `?`; `??` is a literal `?` (write
`??|` for the PostgreSQL JSONB operator `?|`). The driver translates the placeholders to its own style and sends the values apart from the text,
so a value can never become SQL. SQL `NULL` is `sql.NULL`, because Lua's `nil` cannot sit in a list.

## Share connections with a pool

A connection serves one task at a time. A `sql.Pool` lends connections and takes them back: `pool:with(function(connection)
... end)` acquires one, runs the function, and gives the connection back whatever happens. If no connection is free before
the acquire deadline, the call fails with `PoolTimeoutError` instead of waiting for ever. The pool checks a connection's
health before lending it, retires it after its maximum lifetime or idle time, resets its session when it returns, and
discards one that failed for a reason other than a database error (a cancelled call may have left an answer unread).
The pool keeps the URL out of its fields, so that a logged pool does not show the password.
`pool:stats()` counts the idle, lent and waiting ones.

## Run a transaction

`sql.transaction(connection, fn)` sends `BEGIN`, runs `fn`, then `COMMIT` if it returns and `ROLLBACK` if it raises (the
error is raised again). A transaction inside another is a **savepoint**: its failure undoes only its own part. Options give
the isolation level (`read committed`, `repeatable read`, `serializable`) and `read_only`, on the outermost transaction.
The rollback is sent even when the task is being cancelled (it has 5 seconds), and a `COMMIT` that fails is followed by a
`ROLLBACK`, so the connection is not left inside the transaction. `tx:commit()` and `tx:rollback()` only decide how it
ends: the statement is sent when `fn` returns, and a `fn` that raises rolls back even after `tx:commit()`.

<!-- example: packages/sql/examples/hecate.sql.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back
-- when it fails; a nested one is a savepoint.
-- The fake driver stands in for a real one: it records what it is sent.
local sql = require("hecate.sql")

local connection = sql.FakeDriver():connect("fake://")

sql.transaction(connection, function(tx)
  connection:execute("INSERT INTO books (title) VALUES (?)", { "Dune" })
  local ok = pcall(sql.transaction, connection, function()
    connection:execute("INSERT INTO books (title) VALUES (?)", { "Dune" })
    error("duplicate title", 0)
  end)
  print(ok)
  -- Prints: false
end)

local sent = {}
for _, statement in ipairs(connection.statements) do sent[#sent + 1] = statement.text end
print(table.concat(sent, "\n"))
-- Prints: BEGIN
-- INSERT INTO books (title) VALUES (?)
-- SAVEPOINT hecate_sp_2
-- INSERT INTO books (title) VALUES (?)
-- ROLLBACK TO SAVEPOINT hecate_sp_2
-- RELEASE SAVEPOINT hecate_sp_2
-- COMMIT
```

The depth is kept per connection, so two tasks must not share a connection inside a transaction: the pool lends it to one
at a time.

## Know which error you got

Every failure is a `DatabaseError`, and the SQLSTATE code of the server picks the subclass: `IntegrityViolationError`
(unique, foreign key, not null), `SerializationFailureError` and `DeadlockDetectedError` (retry the transaction),
`SyntaxError`, `ConnectionError`, `PoolTimeoutError`, `TransactionError`. Catch the class you can act on and let the others
go up. The messages that Hecate writes never contain a parameter value; the message of a database server may quote one
(a name it does not know, for example), so treat it as untrusted text.

## Watch what runs

`sql.Instrumentation` records each statement as a debug event, warns when one exceeds a threshold, keeps counters, and calls
a hook you give it. It logs the text of a statement and its duration, **never the parameters**.

The connections of PostgreSQL, MySQL, MariaDB and SQLite have one already: set the severity to `debug` to see every statement in
the log, the queries of the ORM included. A statement that takes a second or
more is also reported as a warning (`sql.slow_query`), with its text only when the severity is `debug`. Give the option
`instrumentation` of `connect` one of yours for another threshold, or `false` for none. The statements of a PostgreSQL pipeline are not measured. Since the text is logged, pass values as parameters and do not write secrets
into a statement.

## Test without leaving rows behind

`sql.fixture.transactional(case, { connect = ... })` opens a transaction before each test and rolls it back after it, so a
test sees a clean database and leaves it clean; the code under test uses savepoints. When test workers run in parallel on
one database, `worker_schema` gives each worker its own schema name (`create_worker_schema` creates it, with the
statements of PostgreSQL). `sql.FakeDriver` answers scripted results and records every
statement and its parameters, for tests that need no server; `sql.conformance.add` is the suite every driver must pass.

## Translate a query for each dialect

A query built with `hecate.query` knows no database. `connection:execute(tree)` asks the driver which dialect it speaks
(and which server version), translates the tree, then sends the text and the parameters apart. You can also translate by
hand with `sql.dialect.translate(descriptor, tree)`. Every name is quoted the way the dialect wants it, with the quote
character doubled; the values are never written into the text; the constants of a table definition are escaped.

<!-- example: packages/sql/examples/hecate.sql.translate.lua -->
```lua
-- One query tree, one text per dialect: names are quoted, values stay out
-- of the text as parameters, and what a server lacks is refused.
local query = require("hecate.query")
local sql = require("hecate.sql")

local books = query.relation("books")
local find = query.from(books):selection(books.title:equals("Dune")):projection(books.id)

local function translate(dialect, tree)
  return sql.dialect.translate({ dialect = dialect }, tree)[1]
end

print(translate("postgresql", find).text)
-- Prints: SELECT "books"."id" FROM "books" WHERE "books"."title" = $1
print(translate("mysql", find).text)
-- Prints: SELECT `books`.`id` FROM `books` WHERE `books`.`title` = ?
print(translate("sqlserver", find).text)
-- Prints: SELECT [books].[id] FROM [books] WHERE [books].[title] = @p1
print(translate("sqlite", find).parameters[1])
-- Prints: Dune

-- SQL Server writes RETURNING as OUTPUT; MySQL has no equivalent.
local add = query.insert(books, { "title" }):values({ "Dune" }):returning(books.id)
print(translate("sqlserver", add).text)
-- Prints: INSERT INTO [books] ([title]) OUTPUT INSERTED.[id] VALUES (@p1)

---@type boolean, any
local ok, err = pcall(translate, "mysql", add)
print(ok, err.context.reason)
-- Prints: false	unsupported_capability
```

Dialects differ, and the translator says so instead of guessing. A construct the dialect lacks (`FULL JOIN` on MySQL, an
`ALTER COLUMN` on SQLite) raises a `TranslationError` with the reason `unsupported_feature`. `RETURNING` depends on the
server: MariaDB 10.5 and later, SQLite 3.35 and later, and PostgreSQL have it; SQL Server writes it as `OUTPUT`; MySQL has
none. When the version the driver reported is too old, or unknown, the reason is `unsupported_capability`. SQL Server pages
with `OFFSET ... FETCH`, which needs an `ORDER BY`: a `limit` without `ordering` is refused (`ordering_required`).

Each dialect also holds the limits of its database. A `decimal` beyond the digits the database stores, or a `varchar`
longer than it allows, is refused (`type_limit`) instead of being sent. The descriptor of a driver reports the same
facts (`sql.dialect.describe`): `capabilities.type_limits`, and `capabilities.transactional_ddl`, which says whether a
schema change is rolled back with its transaction (PostgreSQL, SQLite and SQL Server) or commits at once (MySQL and
MariaDB). The translators also implement `hecate.query.Evaluator`: `sql.evaluator(descriptor):compile(tree)` returns a
plan with the statements and the parameters, without sending anything.
