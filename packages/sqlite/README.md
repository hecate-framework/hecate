# `hecate-sqlite`

> SQLite driver: hecate.sql over the Rust library rusqlite, one worker thread per connection.

| | |
|---|---|
| Module | `hecate.sqlite` |
| Rock | `hecate-sqlite` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha — delivered in Phase 4: the `hecate.sql` driver over the Rust binding of `rusqlite` (bundled SQLite 3.55.0), one worker thread per connection, passes the conformance suite against the real module in CI (no server needed); macOS and Windows build and load the module in CI; the `db-*` end-to-end scenarios are not done |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net), [`sql`](../sql) |
| Used by | — |
| Native code | `hecate.sqlite.native` (Rust: `rusqlite`, [`native/README.md`](native/README.md)) |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0038](../../docs/adr/0038-sqlite-binds-rusqlite.md) (accepted), [ADR 0037](../../docs/adr/0037-database-drivers-bind-rust-libraries.md) |
| Agent | [`pkg-sqlite`](../../.claude/agents/pkg-sqlite.md) |
| Repository | read-only mirror `hecate-framework/hecate-sqlite`, generated from this directory (ADR 0017) |

## Responsibilities

- the `hecate.sql` interfaces over the native module: options, calls, transactions, reset, cancellation, the error mapping
- SQLite itself, the statement cache and the tuples of a result are `rusqlite` and the native module (in `native/`)
- connections that never block the reactor: the database of a connection lives on a worker thread of the native module
- prepared statements, transactions, WAL mode defaults
- in-memory databases for tests

## Non-goals

- SQLite extensions loading (compiled out)

## Standards and references

- SQLite C API and documentation: [result codes](https://sqlite.org/rescode.html), [`sqlite3_interrupt`](https://sqlite.org/c3ref/interrupt.html), [quirks](https://sqlite.org/quirks.html)

## Public API

| Name | What it is |
|---|---|
| `sqlite.connect(target, overrides?, defaults?)` | *Suspends.* Opens a database from `sqlite://:memory:`, `sqlite:///path/to.db?readonly=true` or an options table (`ConnectOptions`: `path` (default `:memory:`), `readonly`, `busy_timeout` (5000 ms), `foreign_keys` (default on), `journal_mode` (default `wal` for a file that is not read-only), `inline` (default true: short reads run on the calling thread, see Short reads; `false` sends every call to the worker), `max_rows` (default unbounded: a call that would return more rows fails, the connection stays usable), `statement_cache_size` (default 100, 0 for none), `connect_timeout` (default 10 s), `logger`, `instrumentation` (a `sql.Instrumentation`, or `false`; default: every statement as `sql.query` at debug severity, parameters never, and `sql.slow_query` from one second, with the text only when debug is enabled), `native`). An unknown option is an `ArgumentError`. |
| `sqlite.driver(defaults?)`, `sqlite.Driver(defaults?)` | The `hecate.sql.Driver`: `connect(target)` and `descriptor()`; what `sql.Pool` takes. |
| `Connection:query(text, parameters?)`, `:execute(...)` | *Suspend.* Run one statement or an expression tree of `hecate.query`; `?` (a list) or `:name` (a table) placeholders (OQ-178), bound never interpolated; a `sql.ResultSet` with `affected`, `last_insert_id` and `columns()` (`name` and the declared `type`). |
| `Connection:prepare(text)` | *Suspends.* A `Statement` (`execute`, `query`, `close`), prepared now. |
| `Connection:transaction(fn, options?)` | `BEGIN`/`COMMIT`/`ROLLBACK`, savepoints when nested; only `serializable` isolation, no `read_only`. |
| `Connection:ping()`, `:reset()` | *Suspend.* Liveness; rolls back a transaction left open (for the pool). |
| `Connection:descriptor()`, `:server_version()`, `:is_closed()`, `:close()` | Dialect and capabilities, the SQLite version, state, close (never suspends, idempotent, also on garbage collection). |
| `sqlite.parse_url(url)` | The options of a URL. |
| `sqlite.sqlstate_of(code, message)` | The SQLSTATE that stands for an extended result code, or `nil`. |

Errors follow `hecate.sql` (with `context.sqlstate` and `context.native_code`, the extended result code):
`IntegrityViolationError` (`context.kind`: `unique`, `foreign_key`, `not_null`, `check`), `SyntaxError`,
`SerializationFailureError` (busy or locked), `ConnectionError`; a statement refused for its number of parameters is an
`ArgumentError`, and so are native `$n` placeholders that do not first appear in the order `$1`, `$2`, ... (SQLite numbers
them by appearance, so the values would be bound to the wrong places). A string parameter is bound as text when it is UTF-8 and as a blob otherwise; a NUL is kept.

Guide: [Use SQLite](../../website/user/en/guide/handle-real-traffic/use-sqlite.md).

## Short reads

A read-only `SELECT`, `VALUES` or `WITH` statement (SQLite's `sqlite3_stmt_readonly`, and the first word of the text; never a
`PRAGMA`) that returns at most 256 rows and 64 KiB of text runs **on the calling thread** when the worker is idle: no thread
hop, no socket (`start` returns true, `native/README.md`). It is bounded to about 250 µs by a progress handler, and the busy
handler gives up at once, so a lock never holds the reactor; a statement that is interrupted, finds a lock or returns more is
run again, from the start, by the worker (nothing that writes ever runs on the calling thread, and SQLite does not roll a
transaction back for a read it interrupts). Writes, `BEGIN`, `SAVEPOINT`, `ATTACH`, `PRAGMA`, `VACUUM` and
`RETURNING` statements always go to the worker. Measured (`bench`, 3 runs): 13 000 point queries per second on the worker,
141 000 with the short reads (132 000 with a parameter). **The reactor is held for about 0.3 ms per such statement** (median
0.3 ms, usually below 0.6 ms in the measure of 6 query shapes; rare stalls of about 15 ms were seen when the allocator had just
returned a very large result to the system). A statement whose work is one long step (a sort, an index built on the fly) is
interrupted only between steps, and a read on a file database may wait for the disk: open it with `inline = false` if that
matters more than the speed.

## Hardening

No extension loading (`SQLITE_OMIT_LOAD_EXTENSION` at compile time, and the `load_extension` feature of `rusqlite` is off);
a double-quoted token is an identifier, never a string (`SQLITE_DQS=0` and the connection setting); foreign keys on; the
defensive mode of SQLite on (`SQLITE_DBCONFIG_DEFENSIVE`: no writes to the schema tables or shadow tables); `build-native`
passes the compile-time flags to cargo and a test checks the compiled options of the loaded module; on Linux the module is
linked `nodelete`, so a worker cannot outlive its code;
the native crate has no `unsafe` code and one thread per connection (`SQLITE_OPEN_NO_MUTEX`); messages hold no value
(`rusqlite`'s text of a failing statement, which quotes it, is not used; see the limits).

## Limitations

- A call that goes to the worker costs a hop between two threads and a loopback socket round trip: about 13 000 per second
  on one connection (see Short reads for the calls that do not).
- A call that is cancelled or whose deadline expires interrupts the statement (`sqlite3_interrupt`) and **closes the
  connection**; SQLite rolls back the transaction it belonged to. A call that waits for a lock is ended too (the busy
  handler of the module watches the cancellation; `busy_timeout` is implemented by it).
- `sql.Date`, `sql.Timestamp` (offset 0), `sql.Decimal` and `sql.Uuid` are bound as their text (`hecate.sqlite.codecs`);
  SQLite has no such types, so they are read back as text, or a number from a `NUMERIC` column. A decimal of more than 15
  significant digits and an `sql.Array` raise `ArgumentError`. A boolean is read back as 0 or 1 (`hecate.orm` reads an
  attribute declared `types.boolean` as a boolean).
- One statement per call. A result is held whole (twice: the worker's copy, then the Lua tables); only `max_rows` bounds it,
  and it counts rows, not bytes, and is unbounded by default. A statement that fails for `max_rows` after writing (`INSERT ...
  RETURNING` outside a transaction) has already committed its writes.
- `path` must be trusted: `file:` URIs are honoured (`SQLITE_OPEN_URI` is always on, so `file:x.db?vfs=...&mode=...` selects
  modes) and `ATTACH DATABASE` opens or creates any file the process can write; do not build either from user input.
- A string parameter that is valid UTF-8 (a NUL included) is always bound as TEXT; only a string that is not valid UTF-8 is
  bound as a BLOB, and there is no way to force a BLOB for valid UTF-8 bytes.
- `last_insert_id` is reported after `INSERT` and `REPLACE` (and a `WITH` statement holding one) only, never after `UPDATE` or
  `DELETE`. An upsert that only updated (`ON CONFLICT ... DO UPDATE`) and an insertion into a `WITHOUT ROWID` table report
  the rowid of an earlier insertion (<https://sqlite.org/c3ref/last_insert_rowid.html>): use `RETURNING` when it matters.
- The message of a failure names objects, but SQLite may quote a fragment of the statement in it (`near "'x'": syntax error`, a
  `CHECK` expression): do not write secrets into the text of a statement (OQ-111). A few messages of SQLite also quote a
  **parameter** that it could not use (`bad JSON path: '...'`, a full-text search expression, the file of `ATTACH`): the
  driver passes them on as they are, so do not log such an error where the value must not appear.
- `reset()` rolls back a transaction and nothing else: a `PRAGMA`, a temporary table or an attached database stays.
- An in-memory database is private to its connection and is lost when it closes.
- `close()` does not wait for the database to close. Opening a WAL database right after its last connection closed can raise
  `ConnectionError` (`database is locked`) when `busy_timeout` is short: keep the default (5000 ms) or retry the open (OQ-203).
- `journal_mode = wal` is requested, not verified: on a file system without shared memory SQLite keeps another mode.
- `columns` carry the type as declared (`sqlite3_column_decltype`: `INTEGER`, `VARCHAR(20)`, `NUMERIC(10, 2)`, as written in the `CREATE TABLE`, through a view or a join); an expression or an aggregate column has no `type`, and SQLite's own typing is per value, not per column.
- The module needs a Rust toolchain to build (`lua tools/run.lua build-native sqlite`); the SQLite of the crate is
  compiled with it (about 9 MB of C source compiled, nothing vendored in this repository).

## Benchmark

`lua packages/sqlite/benchmarks/bulk.lua` (no server: an in-memory database; `lua tools/run.lua bench sqlite/bulk`)
measures large results (narrow, mixed and wide rows) and point queries through `hecate.sqlite`, and, when the Lua rocks
`lsqlite3complete`, `lsqlite3` or `luasql-sqlite3` are installed, the same queries through them (in process, without
`hecate.sql`). Option: `HECATE_BENCH_ROWS`. Measured on 2026-12-30 (Linux, one machine, 50 000 rows, 3 runs, the figures are indicative): about 800 000 narrow,
285 000 mixed and 72 000 wide rows per second, 141 000 point queries per second and 132 000 with a parameter; with
`HECATE_BENCH_INLINE=0` (every call on the worker) the point queries are 13 000 to 14 000 and 13 000. The first version of
this driver, a C binding on the process's own thread, measured 1 680 000, 528 000 and 119 000 rows per second and 284 000 point
queries per second (OQ-182).

## Layout

```text
src/hecate/sqlite/init.lua        public entry point
src/hecate/sqlite/connect.lua     options, URL, opening the native module
src/hecate/sqlite/connection.lua  connection: calls, statements, cancellation, reset
src/hecate/sqlite/errors.lua      the result codes, the failure mapping
src/hecate/sqlite/driver.lua      the sql.Driver
native/                           the Rust crate
tests/unit/  examples/  benchmarks/
```
