# `hecate-sql`

> Driver-agnostic SQL interfaces (drivers, connections, prepared statements, transactions and savepoints, connection pool, type mapping, instrumentation) and the translators from the query expression tree to each SQL dialect.

| | |
|---|---|
| Module | `hecate.sql` |
| Rock | `hecate-sql` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha — delivered in Phase 4: interfaces, errors, URLs, placeholders, pool, transactions, type mapping, instrumentation, fake driver, conformance suite, test fixtures, and the translator core with the PostgreSQL, MySQL, MariaDB, SQLite and SQL Server dialects; the PostgreSQL, MySQL and SQLite drivers translate with `sql.dialect.run`; no SQL Server driver yet (Phase 5) |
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
| `sql.Pool` | Connection pool: acquire deadline (`PoolTimeoutError`), health check (given up after the same number of seconds), maximum lifetime, idle time, `reset` on return, `with`, `close`, `stats`. No field holds the URL. |
| `sql.transaction(connection, fn, options)` | `BEGIN`/`COMMIT`/`ROLLBACK`; nested calls are savepoints; isolation level and read-only options. The rollback is shielded from cancellation (5 s); a failed `COMMIT` is rolled back. |
| `sql.Decimal`, `sql.Date`, `sql.Timestamp`, `sql.Uuid`, `sql.Array`, `sql.TypeMap` | Value classes (typed values of `hecate.query`, so a tree binds them; `sql.Array`, an immutable sequence, is PostgreSQL only) and the registry that decodes by type name and encodes by class. A translator refuses, in a tree, an array outside PostgreSQL (`unsupported_feature`) and a timestamp whose offset is not 0 (`unsupported_value`). Two decimals of the same number are equal (`1.5 == 1.50`), and each keeps its text. |
| `sql.Instrumentation` | Debug log event, slow-query warning (default 1 s; it holds the statement text only when debug severity is enabled), counters and a hook; parameters are never logged. The PostgreSQL, MySQL, MariaDB and SQLite connections use one by default (option `instrumentation`). |
| `sql.DatabaseError` and subclasses, `sql.error_from_sqlstate` | The error hierarchy and the shared SQLSTATE mapping. |
| `sql.parse_url`, `sql.redact_url` | Connection URLs, and a form of them safe to log (password and secret query options hidden). A password with an unencoded `/`, `?` or `#` is refused. |
| `sql.translate_placeholders`, `sql.bind` | Uniform placeholders (`?` or `:name`, not mixed; `??` is a literal `?`) translated to a driver's style (OQ-178). Already translated text is kept: `?n` (SQLite), and a lone `?` next to a native `$n` (a PostgreSQL operator). A literal is read with backslash escapes in the `question` style (except after `ESCAPE`) and in `E'...'` only in the `dollar` style. |
| `sql.fixture.transactional`, `sql.fixture.worker_schema`, `sql.fixture.create_worker_schema` | Test fixtures: one transaction per test rolled back after it; one schema name per worker of a parallel run (`create_worker_schema` uses PostgreSQL statements). |
| `sql.dialect.translate(descriptor, expression)`, `sql.dialect.translator_for`, `sql.dialect.run(connection, expression, method)` | Translators from a `hecate.query` tree to a dialect (`postgresql`, `mysql`, `mariadb`, `sqlite`, `sqlserver`), selected by the `dialect` of the driver's descriptor; the result is the statements to send, each a `TranslatedStatement` `{ text, parameters }` (one, except `alter_relation`: one per alteration). `connection:execute(expression)` and `connection:query(expression)` translate then send (`FakeConnection` does; a real driver calls `sql.dialect.run`). |
| `sql.evaluator(descriptor)`, `sql.SqlEvaluator`, `sql.SqlPlan` | The translator of a dialect as a `hecate.query.Evaluator` (ADR 0036): `compile(tree)` returns a `SqlPlan` (`statements`, `parameters`); `supports(kind)` is true for every kind the dialect writes, in whole or in part, the parts of a definition included (`array_type` on PostgreSQL only, no `alter_attribute` on SQLite and SQL Server, no `default`, `add_constraint` or `drop_constraint` on SQLite, which cannot alter the constraints of a relation: create it again; elsewhere `drop_constraint` takes the name the server knows, `PRIMARY` for a primary key of MySQL and MariaDB); `supports(kind, feature)` (`query.features`) says what the dialect writes on the reported version (a `FULL JOIN`, `INTERSECT ALL`, `DEFAULT` in `VALUES`, `RETURNING`, `DROP INDEX IF EXISTS`, a change of type or nullability of an attribute), from the same rule as the translation; `compile` raises `UnsupportedNodeError` (`context.kind`, `context.feature`) for a refused kind or feature, while `dialect.translate` called directly raises `TranslationError` `unsupported_feature`. It runs the conformance suite of `hecate.query` (OQ-187). |
| `sql.dialect.describe(dialect, version, extra?)` | A driver's descriptor with what the dialect fixes: `capabilities.transactional_ddl` (PostgreSQL, SQLite, SQL Server yes; MySQL, MariaDB no) and `capabilities.type_limits` (`decimal_precision`, `decimal_scale`, `varchar_length`; none on SQLite). A type beyond them is refused with `TranslationError` `type_limit`. |
| `sql.TranslationError` | A tree the dialect cannot write: `unsupported_shape`, `unsupported_dialect`, `misplaced_rename`, `placeholder_mismatch`, `invalid_text`; and for a dialect: `unsupported_feature` (the dialect lacks it), `unsupported_capability` (`RETURNING` on a server that does not report it), `ordering_required` (SQL Server paging), `type_limit` (a type beyond the limits of the database). |
| `sql.FakeDriver`, `sql.conformance.add` | An in-memory driver that records statements, and the conformance suite every driver must pass. |

Guide: [Use SQL](../../website/user/en/guide/handle-real-traffic/use-sql.md).

## Translation (PostgreSQL)

- Identifiers are quoted with `"` and the quote doubled; parameters are `$n`, numbered in a depth-first, left-to-right walk of the
  tree (not in text order; a parameter node used twice is one placeholder); literals are never written into a query. The
  `constant` nodes of a definition are written inline and escaped (quote doubled; a string with a backslash as `E'...'`,
  numbers as `%d` or `%.17g` with a point, negative numbers in parentheses). The only other text written from a value is the
  validated integer of `LIMIT`/`OFFSET` and the one ASCII character of `LIKE ... ESCAPE`.
- The layers of a query chain become one `SELECT` while they come in the order of SQL clauses; two selections are joined with
  `AND`, an outer ordering replaces an inner one; a layer out of order is refused (`unsupported_shape`: `rename` the inner
  query to make a derived table). Set operators parenthesise both operands.
- `update` and `delete` without `where` or `unrestricted()` are refused, and so is an `insert` without source: every translator calls `statement:check()` first, which raises `hecate.query.InvalidExpressionError` (`incomplete_statement`).
- Types: `SMALLINT`, `INTEGER`, `BIGINT`, `NUMERIC(p, s)`, `TEXT`, `VARCHAR(n)`, `BOOLEAN`, `BYTEA`, `DATE`, `TIME`, `TIMESTAMP [WITH TIME ZONE]`, `UUID`, `JSONB`; identity is `GENERATED BY DEFAULT AS IDENTITY`.

## Translation (other dialects)

| | MySQL 8 | MariaDB 10.5 | SQLite 3.30 | SQL Server 2016 |
|---|---|---|---|---|
| Identifier | `` `x` `` (backtick doubled) | as MySQL | `"x"` | `[x]` (`]]`) |
| Placeholder | `?`, bound in text order | as MySQL | `?n` | `@pn` |
| String | backslash, line feed, carriage return, Control-Z escaped | as MySQL | quote doubled | `N'...'`, quote doubled |
| `RETURNING` | refused | `insert`, `delete` from 10.5 | from 3.35 | `OUTPUT INSERTED`/`DELETED` |
| Identity | `AUTO_INCREMENT` | as MySQL | `INTEGER PRIMARY KEY AUTOINCREMENT` (inline, sole key) | `IDENTITY(1,1)` |
| Paging | `LIMIT`, `LIMIT 18446744073709551615 OFFSET n` | as MySQL | `LIMIT`, `LIMIT -1 OFFSET n` | `OFFSET ... FETCH`, needs `ordering` |
| `NULLS FIRST/LAST` | emulated | emulated | native | emulated |

The version and `capabilities.returning` of the descriptor decide `RETURNING` (an unknown version is refused); what a dialect
lacks is refused with `unsupported_feature` (`FULL JOIN` on MySQL, `ALTER COLUMN` on all four but PostgreSQL, `INTERSECT ALL`
on SQLite and SQL Server, ...). Every decision is listed in OQ-180.

Not yet: the nodes the `query` package defers (upsert, `UPDATE ... FROM`), and a systematic run of the translated statements against real servers (OQ-180, point 10).

## Layout

```text
src/hecate/sql/init.lua   public entry point
src/hecate/sql/translator.lua  shared translator core; dialect/<name>.lua one dialect each
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
