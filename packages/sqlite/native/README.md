# `hecate.sqlite.native`: the contract between the Rust module and the Lua layer

[ADR 0038](../../../docs/adr/0038-sqlite-binds-rusqlite.md), [ADR 0037](../../../docs/adr/0037-database-drivers-bind-rust-libraries.md), OQ-182: `rusqlite` 0.44 (feature `bundled`: the
SQLite amalgamation of `libsqlite3-sys`, nothing is vendored here) does SQLite; this crate is the bridge and builds the
results; the Lua layer implements `hecate.sql`. The crate shares no code with another driver, by design (ADR 0037) and has
no `unsafe` code (`unsafe_code = "forbid"`).

## Threads

One worker thread per connection serves the `rusqlite` connection, which lives in a `Mutex` shared with the Lua thread (opened
`SQLITE_OPEN_NO_MUTEX`: one thread at a time uses it). The worker locks it for each request; the Lua thread only
`try_lock`s it, for a short read (below). The Lua thread sends a request through a channel; the worker stores an owned result in a slot and writes one byte to the
completion socket. Lua state is never touched from the worker: `take()` builds the Lua tables, on the Lua thread. A panic
of the worker still ends in a completion (kind `"closed"`, the connection ends). Dropping the handle, or `close()`, drops
the channel: the worker finishes the request it runs (interrupted, see `close`) and closes the database.

## Waking the reactor (all platforms, public APIs only)

The Lua layer listens on `127.0.0.1:0` (`hecate.net.listen`). `native.open` connects one loopback TCP socket to that port,
synchronously (the backlog accepts it), and `handle:port()` returns its local port. The Lua layer accepts the stream whose
peer port it is (any other peer is closed), then closes the listener. The stream receives one byte each time an operation
has a result to `take`; reading it is cancellable and deadline-aware. The module never blocks the Lua thread after `open`.

## Module functions

`native.open(config, port, constructors) -> handle`, raising only for a malformed `config`. It starts the worker, which opens
the database; the outcome is the first `take()` after a completion byte. `native.version() -> string`: the SQLite version.

`native.compile_options() -> string[]`: the compile options of the SQLite of the module (`PRAGMA compile_options`), which the tests use to check the flags.

`config`: `inline` (default true; false: every call goes to the worker), `path` (default `:memory:`; a `file:` URI is accepted), `readonly`, `busy_timeout` (milliseconds, default 5000; at most 2^31-1: implemented by a busy handler of the module, which sleeps and retries and stops when the timeout has passed or the operation is cancelled),
`foreign_keys` (default true), `journal_mode?` (`delete`, `truncate`, `persist`, `memory`, `wal`, `off`: applied when given;
the Lua layer gives `wal` for a file database that is not read-only), `statement_cache_size` (default 100, 0: none),
`max_rows?`.

Hardening: double-quoted string literals are refused (`SQLITE_DBCONFIG_DQS_DML` and `_DDL` off, and `SQLITE_DQS=0` at
compile time), extension loading is compiled out (`SQLITE_OMIT_LOAD_EXTENSION`, and the `load_extension` feature of
`rusqlite` is off), foreign keys are on unless `foreign_keys` is false, and the defensive mode (`SQLITE_DBCONFIG_DEFENSIVE`) is on. `SQLITE_OPEN_URI` is always on, so `path` must be trusted (`file:` URIs, `ATTACH`). The compile-time flags are `LIBSQLITE3_FLAGS`, set by
`tools/tasks/build_native.lua` in the environment of cargo (and mirrored in `.cargo/config.toml`, which cargo reads only
when it runs from this directory). On Linux `build.rs` links the module `nodelete`.

`constructors`: `null` (a value).

## Short reads (the Lua thread runs them)

`query` may run the statement on the Lua thread, when the operation is a `SELECT`, `VALUES` or `WITH` statement (first word,
no `PRAGMA` anywhere in the text), `sqlite3_stmt_readonly` is true (it is also true for `BEGIN`, `SAVEPOINT`, `ATTACH`: the first
word keeps those out), the lock of the connection is free (the worker is idle), `inline` is true, and the handle is open. The
run is bounded: 250 µs, 256 rows, 64 KiB of text. A progress handler (every 200 virtual machine instructions) interrupts the
statement when the time is spent, and the busy handler gives up at once, so a lock never holds the Lua thread. When the
statement finishes, its outcome is stored as the worker's would be and **`query` returns `true`**: the result is ready,
there is no completion byte, call `take()` at once (the Lua layer skips the read of the socket). When it is interrupted
(`SQLITE_INTERRUPT`), finds a lock (`SQLITE_BUSY`, `SQLITE_LOCKED`), returns more than the bounds or is not read-only, nothing
is kept and the request goes to the worker, as `query` would have done: it returns nothing and a completion byte follows.
A real error (syntax, no such table, `max_rows`, a wrong number of parameters) found on the Lua thread is the error the worker
would give, returned by `take()`. Writing statements never run on the Lua thread, so nothing runs twice with an effect, and
SQLite does not roll a transaction back for a read it interrupts. `cancel()`, `close()` and the deadline keep working for
what runs on the worker. `handle:stats()` returns `{ inline, worker, retried }`: statements run on the Lua thread, requests sent
to the worker, and statements started on the Lua thread and run again by the worker (for tests).

## Handle

Each operation returns nothing at once (but `query`, see Short reads); its result comes from `take()` after one completion byte. One operation at a time
(a second one raises `an operation is already in progress`).

| Call | `take()` result on success |
|---|---|
| (after `open`) | `{ version }` |
| `query(sql, params, count)` | a result (below). Native `$n` placeholders must first appear in the order `$1`, `$2`, ... (else `"argument"`). `count` is the number of parameters (`params` may hold holes: nil or `constructors.null` is NULL); it must be the number SQLite expects (`sqlite3_bind_parameter_count`), else `"argument"`. One statement, prepared through the statement cache |
| `prepare(sql)` | the number of parameters. The statement goes into the cache, so that its errors are reported now |
| `reset()` | 0. Rolls back the transaction left open, if any (`sqlite3_get_autocommit`) |

A **result** is `{ columns = { { name =, type? } }, tuples = { ... }, affected = n, last_insert_id? }`. `type` is the declared type of the column (`sqlite3_column_decltype`, as written in the declaration: `VARCHAR(20)`), absent for an expression or an aggregate. A tuple is a table reachable
by position and by name. `affected` is the number of rows the statement changed (0 when it changed none, whatever the
previous statement did); `last_insert_id` is present after an `INSERT` or `REPLACE` that changed rows (never after `UPDATE` or `DELETE`).

`take()` on failure returns `nil, { kind, message, reason?, number? }`, `kind` one of `"server"` (SQLite refused the
statement; `number` is the extended result code, <https://sqlite.org/rescode.html>), `"connect"` (the database cannot be
opened), `"argument"` (also an empty statement), `"limit"` (`reason = "max_rows"`: the result has more rows than `max_rows`; the connection stays
usable), `"closed"` (the worker ended), `"internal"`. The message is the one of SQLite, which names tables and columns and
holds no row value or parameter, but may quote a fragment of the statement (`near "'x'"`, a `CHECK` expression), so a value written into the text can appear in it (OQ-111), and a few messages quote a parameter SQLite could not use (`bad JSON path`, a full-text expression, the file of `ATTACH`); the whole text of the statement is never part of it.

| Call | Meaning |
|---|---|
| `port()` | the local port of the completion socket |
| `cancel()` | `sqlite3_interrupt`, and a flag the progress and busy handlers read, so that a statement the worker has not started yet is ended too: it fails with `SQLITE_INTERRUPT` (a transaction it belonged to is rolled back by SQLite); returns whether an operation was running. Never blocks Lua |
| `close()` | drops the channel and, while an operation runs, interrupts it; never waits; idempotent; also on garbage collection |

## Values

SQLite integers and reals are Lua integers and floats; TEXT and BLOB are Lua strings of the bytes, NULL is
`constructors.null`. Parameters: nil, boolean (0 or 1), integer, float (NaN is refused: SQLite stores it as NULL), string
(bound as TEXT when it is valid UTF-8, a NUL included; as a BLOB only when it is not: there is no way to force a BLOB).
