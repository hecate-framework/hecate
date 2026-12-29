<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Benchmarks: database scenarios (single query, multiple queries, updates), compared with reference clients of other ecosystems (ADR 0014 performance condition); also measure again the class-bound build of `schema` (P5).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-29T23:11:40Z
- last_update: 2026-12-29T21:41:40Z

## Done

## Next steps

1. Scenarios `db-single`, `db-multiple`, `db-updates` under `benchmarks/scenarios/` (kernel + orm + pool + postgresql), tried against PostgreSQL 16.
2. Reference client of another ecosystem on the same machine, and the report (`docs/reviews/phase-4-benchmarks.md`).
3. P5 measurement (class-bound build of `schema`) on a scenario that builds many instances per request.
4. READMEs, CHANGELOG, roadmap, CI (`benchmarks.yml`).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
