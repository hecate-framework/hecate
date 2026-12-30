<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Example: `examples/crud` (PostgreSQL), integration tests against every driver in CI
- status: waiting-ci
- lock_until: 2026-12-31T00:45:00Z
- last_update: 2026-12-30T23:00:00Z

## Done

- Everything but SQLite (before the merge of #349; see the description of pull request #380).

- SQLite: statement log (`sql.Instrumentation`) in the driver, `examples/crud`, a `sqlite` job in `integration.yml`, docs, roadmap tick.

## Next steps

1. Follow CI on pull request #380; when green, delete this file, mark the pull request ready and ask for the review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- OQ-200 (#381): what the statement log may hold.

## Commands to re-run

```sh
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
```
