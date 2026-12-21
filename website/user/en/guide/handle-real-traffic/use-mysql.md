---
description: Talk to MySQL and MariaDB with hecate.mysql - connect with a URL and TLS, log in with caching_sha2_password, bind parameters, know how values are mapped, run transactions and recover from errors.
order: 14
---

# Use MySQL and MariaDB

*The bookshelf keeps its books in MySQL, or in MariaDB. How do I connect, which Lua value is which column, and what happens when a statement fails?*

`hecate.mysql` is the driver of MySQL and MariaDB for [`hecate.sql`](use-sql.md): it implements the interfaces of that
package (`Driver`, `Connection`, `Statement`) and passes its conformance suite, so the pool, the transactions and the
error classes of `hecate.sql` work with it unchanged. It speaks the client/server protocol itself, in Lua, over
`hecate.net`: there is no client library and nothing to compile. Every call *suspends* the running coroutine while it
waits.

## Connect

`mysql.connect(target)` takes a URL or a table of options and returns a connection (a `<close>` value). The URL is
`mysql://user:password@host:3306/database` (the scheme `mariadb` is accepted too), with the query option `tls`.

<!-- example: packages/mysql/examples/hecate.mysql.connect.lua -->
```lua
-- Connect, bind parameters and read the result. `HECATE_MYSQL_URL` names
-- the server (default mysql://root@127.0.0.1:3306/mysql); the parameters
-- travel apart from the text, in the binary protocol.
local reactor = require("hecate.reactor")
local mysql = require("hecate.mysql")

reactor.run(function()
  local url = os.getenv("HECATE_MYSQL_URL") or "mysql://root@127.0.0.1:3306/mysql"
  local connection <close> = mysql.connect(url)
  local result = connection:query("SELECT CAST(? AS SIGNED) + CAST(? AS SIGNED) AS total, ? AS name", { 40, 2, "Ada" })
  local row = assert(result:first())
  print(row.total, row.name)
  -- Prints: 42	Ada
end)
```

- **TLS.** `?tls=true` requires TLS and verifies the certificate against the system store (a table of options gives a
  private authority with `tls = { ca_pem = ... }`); verification cannot be switched off. `?tls=prefer` uses TLS when the
  server offers it; without the option the connection is plain.
- **Login.** The driver supports `caching_sha2_password`, the default of MySQL 8 and later. Its fast path works on any
  connection; the full authentication needs TLS, because the alternative (the server's RSA key) is not implemented
  ([OQ-186](../../../../../docs/open-questions.md)). It does **not** support `mysql_native_password`, which needs SHA-1
  ([OQ-45](../../../../../docs/open-questions.md)): the connection fails with `AuthenticationError`. Change the account
  to `caching_sha2_password` to log in. The SHA-256 of the scramble comes from the `luasodium` rock (ADR 0030).
- **Character set.** The session speaks `utf8mb4` from the first packet; there is nothing to configure.
- **A pool.** `mysql.Driver()` is a `hecate.sql.Driver`: `sql.Pool({ driver = mysql.Driver(), url = url })`.
- **Which server.** `connection:is_mariadb()` and `connection:descriptor()` tell MariaDB from MySQL and give the version;
  `hecate.sql` follows the descriptor to choose its translator, and `RETURNING` is available from MariaDB 10.5.

## Bind parameters

Write `?` or `:name` and pass the values apart: they never become SQL. Without parameters the statement goes through the
text protocol; with parameters the driver prepares it, runs it and closes it, and binds the values by their type.
`connection:prepare(text)` gives a `Statement` you run many times, then close.

## Know which Lua value is which type

| MySQL and MariaDB | Lua |
|---|---|
| `TINYINT`, `SMALLINT`, `INT`, `BIGINT` | integer |
| `FLOAT`, `DOUBLE` | float |
| `DECIMAL` | `sql.Decimal` (exact, never a float) |
| `CHAR`, `VARCHAR`, `TEXT` | string |
| `BLOB`, `BINARY`, `JSON` | string of bytes (decode a `JSON` with `hecate.json`) |
| `DATE` | `sql.Date` |
| `DATETIME`, `TIMESTAMP` | `sql.Timestamp` (offset 0: the column holds no zone) |
| `TIME`, a zero date | the text the server sends |
| NULL | `sql.NULL` |

A `Timestamp` with a non-zero offset is refused as a parameter, because a `DATETIME` has no zone: convert it to UTC first.

## Run a transaction

`connection:transaction(fn)` commits when the function returns and rolls back when it raises; inside a transaction it
opens a savepoint. The isolation level and the access mode are set with `SET TRANSACTION` just before an outermost
transaction. MySQL and MariaDB **commit at each DDL statement**: a schema change inside a transaction is not undone by a
rollback (`hecate.sql` knows it: its MySQL and MariaDB translators report `transactional_ddl = false`).

<!-- example: packages/mysql/examples/hecate.mysql.Connection.transaction.lua -->
```lua
-- A transaction commits when the function returns and rolls back when it
-- raises; a unique violation is an IntegrityViolationError. Run it on a
-- server whose `HECATE_MYSQL_URL` user may create temporary tables.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")

reactor.run(function()
  local url = os.getenv("HECATE_MYSQL_URL") or "mysql://root@127.0.0.1:3306/mysql"
  local connection <close> = mysql.connect(url)
  connection:execute("CREATE TEMPORARY TABLE books (isbn VARCHAR(20) PRIMARY KEY)")
  connection:transaction(function()
    connection:execute("INSERT INTO books VALUES (?)", { "978-0" })
  end)
  local ok, err = pcall(connection.execute, connection, "INSERT INTO books VALUES (?)", { "978-0" })
  ---@cast err any
  print(ok, core.is_instance_of(err, sql.IntegrityViolationError), err.context.kind)
  -- Prints: false	true	unique
end)
```

## Know which error you got

A server error becomes the class of `hecate.sql` that its SQLSTATE and its code name (`IntegrityViolationError` with
`context.kind` `unique`, `foreign_key`, `not_null` or `check`, `DeadlockDetectedError`, ...), with `context.native_code`
and `context.sqlstate`. A message that would quote a value names the condition only. After a server error the session is
usable again; a failure of the transport or a protocol violation closes the connection, and the pool discards it.

## What it does not do

The X Protocol; `mysql_native_password` and the RSA exchange of `caching_sha2_password` without TLS; compression; the
`LOAD DATA LOCAL INFILE` request of a server (it is refused).
