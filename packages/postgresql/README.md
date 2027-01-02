# `hecate-postgresql`

> PostgreSQL driver: hecate.sql over the Rust library tokio-postgres.

| | |
|---|---|
| Module | `hecate.postgresql` |
| Rock | `hecate-postgresql` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha — delivered in Phase 4; unit tests on a double of the native module; integration tests in CI against PostgreSQL 18 and 19 on Linux (`integration.yml`) and against the server of the runner image on Linux, macOS and Windows (`ci.yml`); the `db-*` end-to-end scenarios are in [`benchmarks/`](../../benchmarks/README.md) |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net), [`sql`](../sql), [`log`](../log) |
| Used by | — |
| Native code | `hecate.postgresql.native` (Rust: `tokio-postgres`, [`native/README.md`](native/README.md)) |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0037](../../docs/adr/0037-database-drivers-bind-rust-libraries.md) |
| Agent | [`pkg-postgresql`](../../.claude/agents/pkg-postgresql.md) |
| Repository | read-only mirror `hecate-framework/hecate-postgresql`, generated from this directory (ADR 0017) |

## Responsibilities

- the `hecate.sql` interfaces over the native module: options, calls, transactions, `COPY`, `LISTEN/NOTIFY`, cancellation,
  pipelining, the error mapping
- the protocol, login, TLS, the statement cache and the decoding of values are `tokio-postgres` (in `native/`)

## Non-goals

- logical replication (later)

## Public API

| Name | What it is |
|---|---|
| `postgresql.connect(target, overrides?)` | Opens a session from a URL (`postgresql://user:password@host:port/database?sslmode=&application_name=&connect_timeout=`) or an options table (`ConnectOptions`: `host`, `port`, `user`, `password`, `database`, `tls`, `application_name`, `parameters`, `connect_timeout` (default 10 s), `on_notice`, `on_notification`, `max_queued_notifications`, `logger`, `instrumentation`, `statement_cache_size` (default 256), `statement_cache_bytes` (default 5 MiB), `max_rows`, `allow_cleartext_auth` (default false), `native`). `tls` is `true`, `false`, `"prefer"` or a table (`ca_pem`, `cert_pem`, `key_pem`, `server_name`); it defaults to required and verified for a host that is not local, `"prefer"` for `localhost` and the loopback addresses; the certificate is verified there too, and the error of a refused one names `sslmode=disable`. Every statement is logged (`sql.query`, debug severity, text only) through `logger` or `log.default()`, with a warning (`sql.slow_query`) from one second, which holds the text only when debug severity is enabled; a literal written into the text is logged with it; `instrumentation` replaces this (a `sql.Instrumentation`, or `false`). The statements of `pipeline` are not measured. |
| `postgresql.Driver(defaults?)` | The `hecate.sql.Driver`: `connect(target)` and `descriptor()`; what `sql.Pool` takes. |
| `Connection:query(text, parameters?)`, `:execute(...)` | Run a statement or an expression tree of `hecate.query`; `$n` or `:name` / `?` placeholders, bound never interpolated; a `sql.ResultSet`. |
| `Connection:prepare(text)` | A `Statement` (`execute`, `query`, `close`) prepared now. |
| `Connection:transaction(fn, options?)` | `BEGIN`/`COMMIT`/`ROLLBACK`, savepoints when nested (`hecate.sql.transaction`). Raises (`25P02`) instead of committing when a failed statement aborted the transaction, even if `fn` caught its error. |
| `Connection:pipeline(fn)` | Many statements at once, one result or error per statement. |
| `Connection:copy_from(statement, source)`, `:copy_to(statement, sink?)` | `COPY ... FROM STDIN` and `TO STDOUT`. |
| `Connection:listen`, `:unlisten`, `:notify`, `:next_notification` | LISTEN/NOTIFY; `on_notification` or a bounded queue (drops are logged). `on_notice` and `on_notification` cannot use their own connection (`StateError`): it is held while they run. |
| `Connection:cancel()` | Cancels the running statement. A call that is cancelled or whose deadline expires does it by itself (at most 5 s), then closes the connection. |
| `Connection:ping()`, `:reset()`, `:descriptor()`, `:close()`, `:terminate()` | Liveness, restore for the pool (`ROLLBACK`, then everything `DISCARD ALL` does except dropping prepared statements, in one round trip), dialect and server version, close. |
| `Connection:server_version()`, `:backend_pid()`, `:is_secure()`, `:is_closed()` | The session. |
| `postgresql.parse_url(url)` | The options of a URL. |
| `postgresql.codecs` | `array_literal(list)` and `encode(value)`: how a parameter is written (a list or an `sql.Array` as an array literal, a value class of `hecate.sql` as its text). |
| `postgresql.Notification`, `postgresql.Notice` | Read-only values: `pid`, `channel`, `payload`; `severity`, `sqlstate`, `message`, `hint`. |
| `postgresql.AuthenticationError`, `postgresql.ProtocolViolationError` | The errors of this package; server errors are the classes of `hecate.sql` with `context.sqlstate`. |

Guide: [Use PostgreSQL](../../website/user/en/guide/handle-real-traffic/use-postgresql.md).

## Limitations

- `numeric` holds about 28 significant digits; beyond, `NaN` and infinity are errors, never rounded (cast to `text`).
- `timestamptz` comes back in UTC (offset 0).
- Several statements in one text (and transaction and session commands) use the simple query protocol: their values are strings.
- A type without a mapping is an error: cast it with `::text`.
- A statement must be UTF-8 without NUL (`ArgumentError`).
- A `pipeline` statement whose cached plan became stale (after `ALTER TABLE`) fails once; it is prepared again at its
  next run.
- A server that asks for the password in clear text on a connection without TLS is refused
  (`AuthenticationError`, reason `cleartext_refused`) unless `allow_cleartext_auth = true`.
- `copy_to` returns the number of rows, `nil` in the binary format.

## Behaviour worth knowing

- **Waking the reactor.** The module runs on its own thread and signals the Lua side through two loopback TCP connections
  ([`native/README.md`](native/README.md)). Nothing reads in the background: notifications and notices are handled after a
  call, or while `next_notification` waits.
- **Safe content (OQ-111).** An error message and its context never hold row data, the password or a parameter value, with
  one exception: a name the server quotes (of a table, type or setting) is kept, even when it was passed as a parameter.

## Tests

- `tests/unit`: run without a server or the module, on a double of the module (`tests/unit/double.lua`), with the
  conformance suite of `hecate.sql`.
- `tests/integration`: `server_test.lua` runs against a server named by `HECATE_POSTGRESQL_URL` (`HECATE_POSTGRESQL_TLS_URL`
  and `HECATE_POSTGRESQL_CA_FILE` for TLS, `HECATE_REQUIRE_POSTGRESQL=1` to fail instead of skip) and needs the module built.
- `benchmarks/bulk.lua`: large result sets and point queries against a real server, next to `psql` and `pgbench` when
  installed (`lua tools/run.lua bench postgresql/bulk`).

## Layout

```text
src/hecate/postgresql/init.lua        public entry point
src/hecate/postgresql/connect.lua     options, URL, opening the native module
src/hecate/postgresql/connection.lua  session: calls, COPY, notifications, cancel, pipeline
src/hecate/postgresql/codecs.lua      parameters
src/hecate/postgresql/errors.lua      errors, failure mapping
src/hecate/postgresql/events.lua      Notification and Notice
src/hecate/postgresql/driver.lua      the sql.Driver
native/                               the Rust crate
tests/unit/  tests/integration/  examples/  benchmarks/
```
