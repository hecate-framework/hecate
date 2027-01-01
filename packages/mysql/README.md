# `hecate-mysql`

> MySQL and MariaDB driver: hecate.sql over the Rust library sqlx.

| | |
|---|---|
| Module | `hecate.mysql` |
| Rock | `hecate-mysql` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha — delivered in Phase 4; tested in CI against MySQL (Linux) and, in the integration workflow, MySQL 8.4 and 9.7 and MariaDB 11.4 and 11.8 with verified TLS; macOS and Windows build and load the module without a server; the `db-*` end-to-end scenarios are not done |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net), [`sql`](../sql) |
| Used by | — |
| Native code | `hecate.mysql.native` (Rust: `sqlx`, [`native/README.md`](native/README.md)) |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0037](../../docs/adr/0037-database-drivers-bind-rust-libraries.md) |
| Agent | [`pkg-mysql`](../../.claude/agents/pkg-mysql.md) |
| Repository | read-only mirror `hecate-framework/hecate-mysql`, generated from this directory (ADR 0017) |

## Responsibilities

- the `hecate.sql` interfaces over the native module: options, calls, transactions, reset, cancellation, the error mapping
- the protocol, login, TLS and the statement cache are `sqlx` (in `native/`)
- MariaDB detection, reported through the descriptor (dialect, server version, capabilities)

## Non-goals

- X Protocol

## Public API

| Name | What it is |
|---|---|
| `mysql.connect(target, overrides?, defaults?)` | Opens a session from a URL (`mysql://user:password@host:port/database?tls=&connect_timeout=`, or `mariadb://`) or an options table (`ConnectOptions`: `host`, `port`, `user`, `password`, `database`, `tls`, `connect_timeout` (default 10 s), `statement_cache_size` (default 100), `max_rows`, `logger`, `instrumentation`, `native`). Every statement is logged (`sql.query`, debug severity, text only) through `logger` or `log.default()`, with a warning (`sql.slow_query`) from one second, which holds the text only when debug severity is enabled; a literal written into the text is logged with it; `instrumentation` replaces this (a `sql.Instrumentation`, or `false`). `tls` is `true`, `false`, `"prefer"` (loopback hosts only, not verified) or a table (`ca_pem`, `cert_pem`, `key_pem`, `server_name`); it defaults to required and verified for a host that is not local. |
| `mysql.Driver(defaults?)` | The `hecate.sql.Driver`: `connect(target)` and `descriptor()`; what `sql.Pool` takes. |
| `Connection:query(text, parameters?)`, `:execute(...)` | Run one statement or an expression tree of `hecate.query`; `?` or `:name` placeholders, bound never interpolated; a `sql.ResultSet`. |
| `Connection:prepare(text)` | A `Statement` (`execute`, `query`, `close`), prepared now. |
| `Connection:transaction(fn, options?)` | `BEGIN`/`COMMIT`/`ROLLBACK`, savepoints when nested, `SET TRANSACTION` for the isolation level and access mode. |
| `Connection:ping()`, `:reset()`, `:descriptor()`, `:close()` | Liveness, restore for the pool, dialect and server version, close. |
| `Connection:server_version()`, `:is_mariadb()`, `:connection_id()`, `:is_secure()`, `:is_closed()` | The session. |
| `mysql.parse_url(url)` | The options of a URL. |
| `mysql.codecs` | `encode(value)`: how a parameter is written. |
| `mysql.AuthenticationError`, `mysql.ProtocolViolationError` | The errors of this package; server errors are the classes of `hecate.sql` with `context.sqlstate` and `context.native_code`. |

Guide: [Use MySQL and MariaDB](../../website/user/en/guide/handle-real-traffic/use-mysql.md).

## Limitations

- A `BOOLEAN` column is a `TINYINT(1)`: it is read back as 0 or 1 (`hecate.orm` reads an attribute declared
  `types.boolean` as a boolean).

- There are no arrays: an `sql.Array` is refused (`ArgumentError`). An `sql.Decimal` is bound as text, which the server
  stores exactly but compares with a `DECIMAL` column as floating-point numbers: equality beyond 15 digits is not exact.

- A server error that rolls back the whole transaction (deadlock 1213, lock table full 1206, record changed 1020, lock
  wait timeout 1205 with `innodb_rollback_on_timeout`) makes the rest of a `transaction` fail with `TransactionError`,
  even if the error is caught. Not seen: a procedure that handles such an error itself, and a transaction opened by
  sending `BEGIN` as a statement.
- One statement per call. Of a `CALL`, the last result set is returned, as `hecate.postgresql` returns the result of the
  last of several statements; a last result set with no rows has no column names.
- `reset()` rolls back and releases named locks. A session that ran `SET`, `USE`, `CALL`, a temporary table or anything
  else that stays is closed at reset, so a pool opens a new one (OQ-195). A stored function that changes the session
  from inside a `SELECT` is not seen.
- `tls.ca_pem` is trusted **in addition to** the system's authorities, not instead of them: `sqlx` 0.9.1 has no way to
  replace them; its next release does (OQ-197). Until then, the environment variable `SSL_CERT_FILE` replaces the
  system's authorities for the whole process.
- A full `caching_sha2_password` login needs TLS (OQ-186).
- A result is held whole; only `max_rows` bounds it. The library accepts packets up to 1 GiB.
- `TIME` and a date that does not exist (the zero date) are text.
- An empty result takes its column names from the cached statement: after an `ALTER TABLE` they may be the former ones
  until the session is renewed.
- The text of a statement is UTF-8; other bytes are bound as parameters.

## Behaviour worth knowing

- **Session.** UTC (`time_zone = '+00:00'`), `utf8mb4`, the server's `sql_mode`. `affected()` counts changed rows.
- **Waking the reactor.** The module runs on its own thread and signals the Lua side through a loopback TCP connection
  ([`native/README.md`](native/README.md)).
- **Cancellation.** A cancelled or expired call sends `KILL QUERY` from a second session, then closes the connection.
- **Safe content (OQ-111).** A server message that quotes a value is replaced by the name of the condition; a syntax
  error still quotes the statement text from the point of the error.

## Tests

- `tests/unit`: run without a server or the module, on a double of the module (`tests/unit/double.lua`), with the
  conformance suite of `hecate.sql`.
- `tests/integration`: `module_test.lua` loads the real module (no server needed); `server_test.lua` runs against a server named by `HECATE_MYSQL_URL` (`HECATE_MYSQL_TLS_URL` and
  `HECATE_MYSQL_CA_FILE` for TLS, `HECATE_REQUIRE_MYSQL=1` to fail instead of skip) and needs the module built.
- `benchmarks/bulk.lua`: large result sets and point queries against a real server
  (`lua tools/run.lua bench mysql/bulk`).

## Layout

```text
src/hecate/mysql/init.lua        public entry point
src/hecate/mysql/connect.lua     options, URL, opening the native module
src/hecate/mysql/connection.lua  session: calls, statements, cancel, reset
src/hecate/mysql/codecs.lua      parameters
src/hecate/mysql/errors.lua      errors, failure mapping
src/hecate/mysql/driver.lua      the sql.Driver
native/                          the Rust crate
tests/unit/  tests/integration/  examples/  benchmarks/
```
