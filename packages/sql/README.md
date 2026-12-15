# `hecate-sql`

> Driver-agnostic SQL interfaces (drivers, connections, prepared statements, transactions and savepoints, connection pool, type mapping, instrumentation) and the translators from the query expression tree to each SQL dialect.

| | |
|---|---|
| Module | `hecate.sql` |
| Rock | `hecate-sql` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress: interfaces, errors, URLs, placeholders, pool, transactions, type mapping, instrumentation, fake driver, conformance suite and test fixtures are written; the dialect translators wait for `query` |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net), [`log`](../log), [`query`](../query) |
| Used by | `migration`, `mysql`, `orm`, `postgresql`, `sqlite`, `sqlserver` |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0014](../../docs/adr/0014-wire-protocol-drivers-in-lua.md) |
| Agent | [`pkg-sql`](../../.claude/agents/pkg-sql.md) |
| Repository | read-only mirror `hecate-framework/hecate-sql`, generated from this directory (ADR 0017) |

## Responsibilities

- interfaces `Driver`, `Connection`, `Statement`, `Transaction`, `Pool`, `ResultSet`
- connection URLs
- pool with deadlines, health checks, lifetimes
- uniform placeholders translated per driver
- `DatabaseError` hierarchy with SQLSTATE
- instrumentation hooks (log, timing)
- translators from the `query` expression tree to a dialect (PostgreSQL, MySQL, MariaDB, SQLite, SQL Server): submodules `hecate.sql.dialect.<name>`, selected from the descriptor (dialect name, server version, capabilities) that each driver reports; `connection:execute(expression)` translates, then sends text and bound parameters to the driver

## Non-goals

- building queries (see `query`); transport and wire protocols (see the drivers)

## Standards and references

- ISO/IEC 9075 (SQL)
- SQLSTATE codes

## Public API

| Name | What it is |
|---|---|
| `sql.Driver`, `sql.Connection`, `sql.Statement`, `sql.Transaction` | The interfaces a driver implements (`hecate.postgresql`, `hecate.sqlite`, ...). |
| `sql.ResultSet`, `sql.NULL` | Columns and tuples of an answer; the sentinel for SQL `NULL` in parameters and tuples. |
| `sql.Pool` | Connection pool: acquire deadline (`PoolTimeoutError`), health check, maximum lifetime, idle time, `reset` on return, `with`, `close`, `stats`. |
| `sql.transaction(connection, fn, options)` | `BEGIN`/`COMMIT`/`ROLLBACK`; nested calls are savepoints; isolation level and read-only options. |
| `sql.Decimal`, `sql.Date`, `sql.Timestamp`, `sql.Uuid`, `sql.TypeMap` | Value classes and the registry that decodes by type name and encodes by class. |
| `sql.Instrumentation` | Debug log event, slow-query warning, counters and a hook; parameters are never logged. |
| `sql.DatabaseError` and subclasses, `sql.error_from_sqlstate` | The error hierarchy and the shared SQLSTATE mapping. |
| `sql.parse_url`, `sql.redact_url` | Connection URLs, and a form of them safe to log. |
| `sql.translate_placeholders`, `sql.bind` | Uniform placeholders (`$1` or `:name`, not mixed) translated to a driver's style (OQ-178). |
| `sql.fixture.transactional`, `sql.fixture.worker_schema`, `sql.fixture.create_worker_schema` | Test fixtures: one transaction per test rolled back after it; one schema per worker of a parallel run. |
| `sql.FakeDriver`, `sql.conformance.add` | An in-memory driver that records statements, and the conformance suite every driver must pass. |

Guide: [Use SQL](../../website/user/en/guide/handle-real-traffic/use-sql.md).

## Layout (once implemented)

```text
src/hecate/sql/init.lua   public entry point
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
