# `hecate-sqlite`

> SQLite driver: C binding to the vendored amalgamation, executed on the libuv thread pool.

| | |
|---|---|
| Module | `hecate.sqlite` |
| Rock | `hecate-sqlite` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress — the synchronous driver of `hecate.sql` (`hecate.sqlite`) works over the C binding; execution on the libuv thread pool waits for OQ-182 |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`sql`](../sql) |
| Used by | — |
| Native code | SQLite amalgamation (public domain) |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0014](../../docs/adr/0014-wire-protocol-drivers-in-lua.md) |
| Agent | [`pkg-sqlite`](../../.claude/agents/pkg-sqlite.md) |
| Repository | read-only mirror `hecate-framework/hecate-sqlite`, generated from this directory (ADR 0017) |

## Responsibilities

- connections executed on libuv thread-pool threads without blocking the reactor
- prepared statements, transactions, WAL mode defaults
- in-memory databases for tests

## Non-goals

- SQLite extensions loading by default

## Standards and references

- SQLite C API

## Public API

- `sqlite.connect(target)`, `sqlite.driver()`: open a database from `sqlite://:memory:`, `sqlite:///path/to.db?readonly=true` or a table
  (`path`, `readonly`, `busy_timeout` (5000 ms), `foreign_keys` (default on), `journal_mode` (default `wal` for a file), `max_rows` (default unbounded: a call that would return more fails), `statement_cache_size` (default 100, 0 for none)).
- `Connection`: `execute`, `query` (text with `$n` or `:name` placeholders, or an expression tree of `hecate.query`),
  `prepare`, `transaction` (savepoints when nested; only `serializable` isolation, no `read_only`), `reset`, `ping`, `close`.
- `Statement`: `execute`, `query`, `close`. `hecate.sqlite.native`: the synchronous binding (internal); `statement:tuples` builds a whole result, tuples included, in one call.
- Errors follow `hecate.sql`: `IntegrityViolationError` (`unique`, `foreign_key`, `not_null`, `check`), `SyntaxError`,
  `SerializationFailureError` (busy or locked), `ConnectionError`.

Calls block the calling thread until the thread-pool execution is built (OQ-182).

## Benchmark

`lua packages/sqlite/benchmarks/bulk.lua` (no server: an in-memory database) measures large results (narrow, mixed and wide
rows) and point queries. Option: `HECATE_BENCH_ROWS`.

## Layout (once implemented)

```text
src/hecate/sqlite/init.lua   public entry point
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
csrc/        native sources
```
