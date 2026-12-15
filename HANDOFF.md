<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `query`: relational-algebra query builder, dialects.
- status: in-progress
- lock_until: 2026-12-15T05:34:09Z
- last_update: 2026-12-15T04:04:09Z

## Done

- Claimed the item. The `sql` item above it depends on `query` (README, `overview.md`: `sql --> query`), which has no code yet, while `query` depends on `core` only. So `query` is the first startable item; `sql` follows.

- Step 1 (core tree: relation, attributes, expressions, selection/projection/ordering/limit/offset/distinct, raw, errors, README, changelog, OQ-173 with issue #325); gates green.

## Next steps

1. Joins and set operators (`union`, `intersection`, `difference`); aggregates, grouping, `having`; sub-queries (`exists`, `in`, rename of a query); CTE.
2. `INSERT`/`UPDATE`/`DELETE` with `RETURNING`.
3. Database-schema DDL API.
4. Website reference (query page with the relational-algebra table), README, French mirror if required, roadmap tick, reviews (`/review-package`), changelog, roadmap tick, reviews.

## Decisions taken (and where they are recorded)

- `query` before `sql`, because of the dependency (this file).
- OQ-173: eight conservative choices of the tree (docs/open-questions.md, issue #325).

## Doubts and questions for the owner

none yet

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
