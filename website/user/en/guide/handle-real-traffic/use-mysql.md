---
description: Talk to MySQL and MariaDB with hecate.mysql - connect with a URL and TLS, log in with caching_sha2_password, bind parameters, know how values are mapped, run transactions and recover from errors.
order: 14
---

# Use MySQL and MariaDB

*The bookshelf keeps its books in MySQL, or in MariaDB. How do I connect, which Lua value is which column, and what happens when a statement fails?*

`hecate.mysql` is the driver of MySQL and MariaDB for [`hecate.sql`](use-sql.md): it implements the interfaces of that
package (`Driver`, `Connection`, `Statement`) and passes its conformance suite, so the pool, the transactions and the
error classes of `hecate.sql` work with it unchanged. The protocol is the Rust library `sqlx`, in a native module of the
package (`lua tools/run.lua build-native mysql` from the sources). Every call *suspends* the running coroutine while it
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

- **TLS.** For a host that is not local, TLS is required and the certificate and name are verified; a table of options
  adds a private authority (`tls = { ca_pem = ... }`) to those of the system, which stay trusted
  ([OQ-197](../../../../../docs/open-questions.md)). For `localhost` and the loopback addresses the default is
  `prefer`: encrypted when the server offers it, **without verification**, which is why it is refused for any other
  host. `?tls=false` never encrypts.
- **Login.** `caching_sha2_password`, the default of MySQL 8 and later, and `mysql_native_password`, which MariaDB uses.
  The full authentication of `caching_sha2_password` needs TLS
  ([OQ-186](../../../../../docs/open-questions.md)): without it the connection fails with `AuthenticationError`.
- **Session.** `utf8mb4`, the time zone UTC, the SQL mode of the server.
- **A pool.** `mysql.Driver()` is a `hecate.sql.Driver`: `sql.Pool({ driver = mysql.Driver(), url = url })`.
- **Which server.** `connection:is_mariadb()` and `connection:descriptor()` tell MariaDB from MySQL and give the version;
  `hecate.sql` follows the descriptor to choose its translator, and `RETURNING` is available from MariaDB 10.5.

## Bind parameters

Write `?` or `:name` and pass the values apart: they never become SQL. A call runs **one** statement, prepared and kept in
the session's cache (`statement_cache_size`, default 100). `connection:prepare(text)` reports the errors of a statement
now and gives a `Statement` you run many times.

## Know which Lua value is which type

| MySQL and MariaDB | Lua |
|---|---|
| `TINYINT`, `SMALLINT`, `INT`, `BIGINT` | integer |
| `FLOAT`, `DOUBLE` | float |
| `DECIMAL` | `sql.Decimal` (exact, never a float) |
| `CHAR`, `VARCHAR`, `TEXT` | string |
| `BLOB`, `BINARY`, `JSON`, `BIT` | string of bytes (decode a `JSON` with `hecate.json`) |
| `DATE` | `sql.Date` |
| `DATETIME`, `TIMESTAMP` | `sql.Timestamp` (offset 0: the column holds no zone) |
| `TIME`, a zero date | the text the server sends |
| NULL | `sql.NULL` |

A `Timestamp` with a non-zero offset is refused as a parameter, because a `DATETIME` has no zone: convert it to UTC first.
`sql.Decimal`, `sql.Date`, `sql.Timestamp` and `sql.Uuid` are bound as their text. There are no arrays: an `sql.Array` is
refused. A `BOOLEAN` column is a `TINYINT(1)`, read back as 0 or 1; the ORM reads it as a boolean when the attribute
declares `types.boolean`.

## Run a transaction

`connection:transaction(fn)` commits when the function returns and rolls back when it raises; inside a transaction it
opens a savepoint. The isolation level and the access mode are set with `SET TRANSACTION` just before an outermost
transaction. MySQL and MariaDB **commit at each DDL statement**: a schema change inside a transaction is not undone by a
rollback (`hecate.sql` knows it: its MySQL and MariaDB translators report `transactional_ddl = false`).

Some errors make the server roll back the **whole** transaction, not the failed statement alone: a deadlock, and a lock
wait timeout when the server sets `innodb_rollback_on_timeout`. Catching such an error does not keep the transaction:
every later statement raises `TransactionError`, and so does `transaction`. Run the whole transaction again.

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

## Know what a pool keeps

When a connection goes back to a pool, a transaction left open is rolled back and named locks are released. A connection
that ran `SET`, `USE`, `CALL`, a temporary table, a user variable or anything else that stays in the session is closed
instead, and the pool opens a new one: nothing reaches the next request, at the price of a new login. Set what every
session needs on the server rather than at each use.

## What it does not do

The X Protocol; several statements in one call; more than the last result set of a `CALL`; the RSA exchange of
`caching_sha2_password` without TLS; compression; the `LOAD DATA LOCAL INFILE` request of a server.
