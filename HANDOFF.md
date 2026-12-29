<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Example: `examples/crud` (PostgreSQL), integration tests against every driver in CI
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-29T23:09:46Z
- last_update: 2026-12-29T21:39:46Z

## Done

- Step 1: `sql.Instrumentation` wired into the `postgresql` and `mysql` connections (options `logger`, `instrumentation`).
- Steps 2 and 3: `examples/crud`, its tests and `hecate migrate` in `integration.yml`; fixed `orm` limit with offset. Tried locally on PostgreSQL 18 and MariaDB 11.8.
- Docs (en, fr), READMEs, CHANGELOG, roadmap note.

## Next steps

1. Review of the diff, then CI of the three platforms and `integration.yml`.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- `hecate.sqlite` is not on `main` (#349, OQ-182): SQLite cannot be covered yet, so the item stays unticked until it is.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
