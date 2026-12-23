# `hecate-migration`

> Versioned, reversible database schema migrations with checksums and CLI integration.

| | |
|---|---|
| Module | `hecate.migration` |
| Rock | `hecate-migration` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress: the runner (`Migrator`: status, apply, rollback, checksums, applied-migration relation) over the connections of `hecate.sql`; reading the `migrations/` directory and `hecate migrate` belong to `cli` (follow-up) |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`sql`](../sql), [`query`](../query), [`log`](../log) |
| Used by | `cli` |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0011](../../docs/adr/0011-orm-data-mapper.md) |
| Agent | [`pkg-migration`](../../.claude/agents/pkg-migration.md) |
| Repository | read-only mirror `hecate-framework/hecate-migration`, generated from this directory (ADR 0017) |

## Responsibilities

- migration files with `up`/`down`
- transactional DDL when supported
- applied-migration relation with checksums
- status, apply, rollback, new
- later: diff from ORM metadata

## Non-goals

- data seeding framework (scripts cover it)

## Standards and references

- —

## Public API

- `migration.from_source(file_name, source)`: a `Migration` from the text of `<id>_<name>.lua`, a file that returns `{ up = function(context) end, down = function(context) end }`.
- `migration.Migration{ id, name, source, up, down? }`: the checksum is the SHA-256 of `source`.
- `migration.Migrator{ connection, migrations, table_name?, transactional_ddl?, logger? }`: `status()`, `apply{ to? }`, `rollback{ steps? }`. Each migration runs in a transaction with its record when the dialect has transactional DDL (not MySQL and MariaDB); it refuses an edited applied migration (`checksum_mismatch`), a vanished one (`missing_migration`), and a rollback without `down` (`irreversible`). A pending migration older than the latest applied one (two developers added migrations in parallel) is applied in order with a warning to the `logger`, never refused. Without transactional DDL, a failed migration is not recorded and its `MigrationError` (`reason = "failed"`) lists the statements already applied in `context.applied_statements`.
- `migration.Context`: `execute`, `query`, `dialect`, `connection`, given to `up` and `down`; statements are expression trees of `hecate.query` or text.
- `migration.MigrationError` (`context.reason`, `context.id`).

## Layout (once implemented)

```text
src/hecate/migration/init.lua   public entry point
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
