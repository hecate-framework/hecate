# Agent context — `hecate.sqlite`

You are working inside `packages/sqlite`. Read the root `CLAUDE.md` first; this file adds
package-specific context. Specialist agent: `pkg-sqlite`.

## Purpose

SQLite driver: hecate.sql over the Rust library rusqlite, one worker thread per connection.

## Read before changing anything

- Specification: `docs/architecture/data-access.md`
- Decisions: `docs/adr/0038-sqlite-binds-rusqlite.md` (accepted), `docs/adr/0037-database-drivers-bind-rust-libraries.md`
- Glossary: `docs/glossary.md` · Coding standards: `docs/architecture/coding-standards.md`
- This package's `README.md` (scope, dependencies, status)

## Boundaries

- Allowed dependencies: `hecate.core`, `hecate.reactor`, `hecate.net`, `hecate.sql`.
  Anything else requires an ADR; `check-boundaries` fails otherwise.
- Native code: `native/` (Rust, no `unsafe`): `rusqlite` with the bundled SQLite, no extension loading, no double-quoted string literals.
- The contract between the module and the Lua layer: `native/README.md`.
- Out of scope: SQLite extensions loading by default.
- If your task needs a change in another package, stop and describe the needed change
  instead of making it (unless the task explicitly spans packages).

## Invariants (must hold after every change)

- Lua state is never touched from the worker thread: it produces owned values, `take()` builds the Lua tables
- one connection, one worker thread; calls of one connection are serialised; the Lua thread never blocks after `open` except for a short read, bounded to about 250 µs, 256 rows and 64 KiB, that never waits for a lock
- nothing that writes runs on the Lua thread: a short read is a `SELECT`, `VALUES` or `WITH` statement that SQLite says is read-only, and what it cannot finish there is run again from the start by the worker
- `close()` never blocks, is idempotent and also runs on garbage collection
- a result, a failure or a panic of the worker always ends in a completion; the driver adds no row value or parameter to a message, and SQLite's own messages, which can quote one, are kept (OQ-205)

## Test strategy

- conformance suite, over the real module (SQLite is in process: no server) and over a double of it
- `hecate test packages/sqlite/tests --leaks`; `cargo clippy --release -- -D warnings` and `cargo fmt --check` in `native/`

Plus, for every change: unit tests for public behaviour, LuaLS annotations on public API
(`---@async` on anything that may suspend), README "Public API" section updated.

## Known pitfalls

- `sqlite3_stmt_readonly` is true for `BEGIN`, `SAVEPOINT`, `ATTACH`: the first word of the text decides as well; the rusqlite `hooks` feature is there for the progress handler only
- the progress handler interrupts between virtual machine instructions: a single long step (a sort, an index built on the fly) is not bounded, and the allocator showed stalls of about 15 ms after a very large result was freed

- `busy_timeout` is implemented by the busy handler of the module (it ends on cancellation, which `sqlite3_interrupt` alone does not do); the compile-time flags reach cargo through `build-native` only
- a cancelled or expired call interrupts the statement and closes the connection (SQLite rolls back the transaction)
- an in-memory database is private to its connection and lost at close

## Standards

- SQLite C API and documentation (result codes, `sqlite3_interrupt`, quirks)
