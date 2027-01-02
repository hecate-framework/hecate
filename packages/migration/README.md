# `hecate-migration`

> Versioned, reversible database schema migrations with checksums and CLI integration.

| | |
|---|---|
| Module | `hecate.migration` |
| Rock | `hecate-migration` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha: the runner (`Migrator`: status, apply, rollback, checksums, applied-migration relation) over the connections of `hecate.sql`; `hecate migrate` of `cli` reads the `migrations/` directory and runs it |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`sql`](../sql), [`query`](../query), [`log`](../log) |
| Used by | `cli` |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0011](../../docs/adr/0011-orm-data-mapper.md) |
| Agent | [`pkg-migration`](../../.claude/agents/pkg-migration.md) |
| Repository | read-only mirror `hecate-framework/hecate-migration`, generated from this directory (ADR 0017) |

## Responsibilities

- migration files: a class that extends `Migration` and defines `up` (and `down`)
- transactional DDL when supported
- applied-migration relation with checksums
- status, apply, rollback (`new`, which writes a file, is `hecate migrate new` of `cli`)
- later: diff from ORM metadata

## Non-goals

- data seeding framework (scripts cover it)

## Standards and references

- —

## Public API

- `migration.from_source(file_name, source)`: a `Migration` from the text of `<id>_<name>.lua`, a file that returns a class extending `migration.Migration`, instantiated with the identifier and name of the file name and the checksum of its text.
- `migration.Migration`: the base class of every migration. A migration overrides `up(context)`, and `down(context)` when it can be undone (by default `down` raises `irreversible`; `is_reversible()` tells). `Migration{ id, name, source }` builds an instance directly (the checksum is the SHA-256 of `source`, CRLF read as LF so that a Windows checkout gives the same one); a class that does not override `up` is refused (`invalid_migration`).
- `migration.Migrator{ connection, migrations, table_name?, transactional_ddl?, logger? }`: `status()`, `apply{ to? }` (none after `to`), `rollback{ steps? }` (the applied ones with the highest identifiers, compared as numbers). Each migration runs in a transaction with its record when the descriptor of the connection reports transactional DDL (not MySQL and MariaDB); it refuses an edited applied migration (`checksum_mismatch`), a vanished one (`missing_migration`), and a rollback without `down` (`irreversible`). A pending migration older than the latest applied one (two developers added migrations in parallel) is applied in order with a warning to the `logger`, never refused. Without transactional DDL, a failed migration is not recorded and its `MigrationError` (`reason = "failed"`) lists the statements already applied in `context.applied_statements`.
- `migration.Context`: `execute`, `query`, `dialect`, `connection`, given to `up` and `down`; statements are expression trees of `hecate.query` or text.
- `migration.MigrationError` (`context.reason`, `context.id`).
- `migration.checksum(text)`: SHA-256 as hexadecimal.

## Limits

- No lock between two runs: start one `apply` or `rollback` at a time (a deployment step, not every instance at boot).
- `status()` creates the applied-migration relation when it is missing.

## Layout

```text
src/hecate/migration/init.lua   public entry point
tests/unit/
examples/
```
