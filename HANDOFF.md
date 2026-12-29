<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Example: `examples/crud` (PostgreSQL), integration tests against every driver in CI
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-29T22:56:00Z
- last_update: 2026-12-29T21:26:00Z

## Done

- Step 1: `sql.Instrumentation` wired into the `postgresql` and `mysql` connections (options `logger`, `instrumentation`).

## Next steps

2. `examples/crud` on PostgreSQL (ORM, migrations, transactions, pagination), with its tests.
3. CI: the example and the drivers against every server; the `hecate migrate` child program against a real driver.
4. Docs (en, fr), READMEs, CHANGELOG, review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- `hecate.sqlite` is not on `main` (#349, OQ-182): SQLite cannot be covered yet, so the item stays unticked until it is.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
