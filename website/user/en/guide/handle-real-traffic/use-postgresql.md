---
description: Talk to PostgreSQL with hecate.postgresql - connect with a URL and TLS, log in with SCRAM-SHA-256, bind parameters, know how values are mapped, load data with COPY, listen for notifications, cancel a statement and recover from errors.
order: 12
---

# Use PostgreSQL

*The bookshelf keeps its books in PostgreSQL. How do I connect, which Lua value is which column, and what happens when a statement fails?*

`hecate.postgresql` is the driver of PostgreSQL for [`hecate.sql`](use-sql.md): it implements the interfaces of that package
(`Driver`, `Connection`, `Statement`) and passes its conformance suite, so the pool, the transactions and the error classes
of `hecate.sql` work with it unchanged. It speaks the frontend/backend protocol version 3 itself, in Lua, over `hecate.net`:
there is no `libpq` and nothing to compile. Every call *suspends* the running coroutine while it waits.

## Connect

`postgresql.connect(target)` takes a URL or a table of options and returns a connection (a `<close>` value). The URL is
`postgresql://user:password@host:port/database`, with the query options `sslmode`, `application_name` and `connect_timeout`.

<!-- example: packages/postgresql/examples/hecate.postgresql.parse_url.lua -->
```lua
-- A PostgreSQL URL gives the options of `postgresql.connect`.
-- `sslmode` says whether TLS is used (`require`, `verify-ca` and
-- `verify-full` all verify the certificate).
local postgresql = require("hecate.postgresql")

local options = postgresql.parse_url("postgresql://app:s3cret@db.example.org:5433/bookshelf?sslmode=require&application_name=web")
print(options.host, options.port, options.database)
-- Prints: db.example.org	5433	bookshelf
print(options.user, options.tls, options.application_name)
-- Prints: app	true	web
```

- **TLS.** `sslmode=require` (and `verify-ca`, `verify-full`, which mean the same here) asks for TLS and verifies the
  certificate against the system store, plus `tls = { ca_pem = ... }` for a private authority; verification cannot be
  switched off. Without `sslmode`, TLS is required for any host that is not local. For `localhost` and the loopback
  addresses the default is `sslmode=prefer`, which uses TLS when the server offers it and a plain connection otherwise;
  `sslmode=disable` (`tls = false` in an options table) never uses it. A host that starts with `/` is the directory of a
  Unix-domain socket.
- **Time limits.** Opening a session is limited to 10 seconds (`connect_timeout`). Bound a query with
  `reactor.deadline(seconds, connection.query, connection, text)`: when it expires, the server is asked to cancel the
  statement and the connection is closed (a pool replaces it).
- **Login.** The driver supports `trust`, `scram-sha-256` (the default of PostgreSQL 14 and later) and `password` (the
  password in clear text, refused unless the connection is encrypted or `allow_cleartext_auth = true`). It does **not**
  support `md5` (it needs MD5, [OQ-45](../../../../../docs/open-questions.md)), Kerberos, GSSAPI or SSPI: the connection fails with
  `AuthenticationError` and `context.reason = "unsupported_method"`. Change the role's password with
  `password_encryption = 'scram-sha-256'` to log in. SCRAM-SHA-256 needs the `luasodium` rock (ADR 0030); the password is
  never sent, and the driver checks that the server knows the verifier.
- **A pool.** `postgresql.Driver()` is a `hecate.sql.Driver`: `sql.Pool({ driver = postgresql.Driver(), url = url })`.

## Bind parameters

Write `?` or `:name` and pass the values apart: they never become SQL. Without parameters the statement goes
through the simple query protocol (and may hold several statements); with parameters the driver prepares it once per
session, keeps it in a cache, and binds the values in the format of the type the server inferred. `connection:prepare(text)`
gives a `Statement` you run many times. A value that does not fit its parameter (`70000` for a `smallint`) raises
`ArgumentError` before anything is sent, and the message never quotes it.

<!-- example: packages/postgresql/examples/hecate.postgresql.connect.lua -->
```lua
-- Connect, bind parameters and read the result. `HECATE_POSTGRESQL_URL`
-- names the server (default postgresql://postgres@127.0.0.1:5432/postgres);
-- the parameters travel apart from the text.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local connection <close> = postgresql.connect(url)
  local result = connection:query("SELECT ?::int4 + ?::int4 AS total, ?::text AS name", { 40, 2, "Ada" })
  local row = assert(result:first())
  print(row.total, row.name)
  -- Prints: 42	Ada
  print(result:columns()[1].type)
  -- Prints: integer
end)
```

## Know which Lua value is which type

| PostgreSQL | Lua |
|---|---|
| `smallint`, `integer`, `bigint`, `oid` | integer |
| `real`, `double precision` | float (`NaN` and the infinities as Lua has them) |
| `numeric` | `sql.Decimal` (exact, never a float; `NaN` and `Infinity` as text) |
| `boolean` | boolean |
| `text`, `varchar`, `char`, `name` | string |
| `bytea` | string of bytes |
| `date` | `sql.Date` |
| `timestamp`, `timestamptz` | `sql.Timestamp` (the offset of the session's time zone; `timestamp` has offset 0) |
| `uuid` | `sql.Uuid` |
| `json`, `jsonb` | the JSON text (decode it with `hecate.json`) |
| arrays | a list, nested for several dimensions; an element NULL is `sql.NULL` |
| NULL | `sql.NULL` |
| anything else (`interval`, `time`, ranges, ...) | the text the server sends |

A date outside the years 1 to 9999, `infinity` and the like come back as text, because a `sql.Date` cannot hold them.

<!-- example: packages/postgresql/examples/hecate.postgresql.codecs.lua -->
```lua
-- The type mapping: values the server sends become Lua values (a
-- `numeric` is a `Decimal`, never a float; NULL is `sql.NULL`), and Lua
-- values are encoded for the type the server inferred.
local sql = require("hecate.sql")
local codecs = require("hecate.postgresql.codecs")

local list = codecs.decode(1007, 0, "{1,2,NULL}") -- an int4[] in text format
print(#list, list[2], list[3] == sql.NULL)
-- Prints: 3	2	true
print(codecs.decode(1700, 0, "-12.50").text)
-- Prints: -12.50
print(tostring(codecs.decode(1082, 0, "2024-02-29")))
-- Prints: 2024-02-29
print(codecs.array_literal({ "a,b", 'say "hi"', sql.NULL }))
-- Prints: {"a,b","say \"hi\"",NULL}
```

## Know which error you got

A server error becomes the class of `hecate.sql` that its SQLSTATE names (`IntegrityViolationError`, `SyntaxError`,
`SerializationFailureError`, ...), with `context.sqlstate`, `severity` and, when the server gives them, `schema`, `table`,
`column`, `datatype` and `constraint`. The message is the server's primary message; the DETAIL, the CONTEXT and the
internal query of the server are dropped because they quote the row or the value that failed, and the message of a data
exception (SQLSTATE class `22`) names the condition only. After an error the session is usable again: the driver reads on
to the server's `ReadyForQuery` first. A failure of the transport, a protocol violation or a cancellation of the wait closes
the connection instead, because the stream can no longer be matched to requests; the pool discards such a connection.

## Send many statements at once

`connection:pipeline(function(p) p:query(...) ... end)` sends the statements in one write and returns the list of their
results in order. An error stops its statement only (each has its own synchronisation point) and appears in the list as a
value; inside a transaction the following statements fail with SQLSTATE `25P02` until the rollback.

## Load and read data in bulk

`connection:copy_from("COPY t FROM STDIN", source)` sends the chunks of a list or of a function and returns the row count;
if the source raises, the load is cancelled on the server and the error is raised again. `connection:copy_to(statement,
sink)` calls the sink for each chunk. The format (text, CSV, binary) is the one of the statement.

<!-- example: packages/postgresql/examples/hecate.postgresql.Connection.copy_from.lua -->
```lua
-- Load rows with `COPY ... FROM STDIN` and read them back with
-- `COPY ... TO STDOUT`. A chunk may split a row anywhere.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local connection <close> = postgresql.connect(url)
  connection:execute("CREATE TEMP TABLE books (id int, title text)")
  print(connection:copy_from("COPY books FROM STDIN", { "1\tDune\n2\tEmma", "\n3\tUlysses\n" }))
  -- Prints: 3
  local rows, chunks = connection:copy_to("COPY (SELECT * FROM books ORDER BY id) TO STDOUT")
  print(rows, (assert(chunks)[2]:gsub("\n", "")))
  -- Prints: 3	2	Emma
end)
```

## Listen for notifications

`connection:listen(channel)` subscribes the session; `connection:notify(channel, payload)` sends. Notifications that arrive
while a statement runs are queued (or given to `on_notification`); `connection:next_notification()` waits for the next one
and can be cancelled with a deadline without losing anything. Use a connection of its own for listening, because the wait
holds the connection. A notification (`postgresql.Notification`) and a notice given to `on_notice` (`postgresql.Notice`)
are read-only values.

<!-- example: packages/postgresql/examples/hecate.postgresql.Connection.listen.lua -->
```lua
-- LISTEN and NOTIFY: one connection listens, another sends. The payload
-- is bound, never written into SQL.
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

reactor.run(function()
  local url = os.getenv("HECATE_POSTGRESQL_URL") or "postgresql://postgres@127.0.0.1:5432/postgres"
  local listener <close> = postgresql.connect(url)
  local sender <close> = postgresql.connect(url)
  listener:listen("bookshelf_events")
  sender:notify("bookshelf_events", "a book was added")
  local notification = reactor.deadline(5, listener.next_notification, listener)
  print(notification.channel, notification.payload)
  -- Prints: bookshelf_events	a book was added
end)
```

## Stop a running statement

`connection:cancel()`, called from another computation, sends a cancellation request on a new connection (with TLS when the
session uses it); the statement fails with SQLSTATE `57014` and the session stays usable. It is best effort: the server never
answers a request. A call that is cancelled or whose deadline (`reactor.deadline`) expires sends the request by itself, then
closes the connection, because its reply is left unread; call `cancel` yourself if you want to keep the session.

## What it does not do

Logical replication; `md5`, Kerberos, GSSAPI and SSPI logins; SCRAM channel binding (`SCRAM-SHA-256-PLUS`); the SASLprep
normalisation of a non-ASCII password; the binary format of dates, `numeric` and arrays (they travel as text).
