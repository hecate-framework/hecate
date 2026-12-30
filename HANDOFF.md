<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Example: `examples/crud` (PostgreSQL), integration tests against every driver in CI
- status: in-progress
- lock_until: 2026-12-31T00:30:00Z
- last_update: 2026-12-30T23:00:00Z

## Done

- Everything but SQLite (before the merge of #349; see the description of pull request #380).

## Next steps

1. Merged `main` (#349, `sqlite`). Run `examples/crud` and its tests on SQLite, add SQLite to the instrumentation of the statement log, to `integration.yml`, to the example and its docs; then tick the item.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- OQ-200 (#381): what the statement log may hold.

## Commands to re-run

```sh
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
```
