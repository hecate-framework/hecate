<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Benchmarks: database scenarios (single query, multiple queries, updates), compared with reference clients of other ecosystems (ADR 0014 performance condition); also measure again the class-bound build of `schema` (P5).
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-29T23:51:42Z
- last_update: 2026-12-29T22:21:42Z

## Done

- Scenarios `db-single`, `db-multiple`, `db-updates` (`benchmarks/lib/db_server.lua`), in `benchmarks.yml`.
- Comparison with Go and `pgx` (5 rounds) and P5: `docs/reviews/phase-4-benchmarks.md`.
- `benchmarks/README.md`, CHANGELOG, `postgresql` README; OQ-201 (#383), OQ-202 (#384).

## Next steps

1. CI, including the `benchmarks` jobs (label `performance`); the performance review is done and its findings fixed.
2. Tick the roadmap item, delete this file, mark the pull request ready.

## Decisions taken (and where they are recorded)

- The reference client is not committed (new third-party dependency): its source is in the report.

## Doubts and questions for the owner

- One reference ecosystem (Go), and PostgreSQL only: no MySQL or MariaDB scenario.
- OQ-200 is taken by #380; OQ-198 and OQ-199 by #377.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
