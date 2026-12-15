<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `query`: relational-algebra query builder, dialects.
- status: in-progress
- lock_until: 2026-12-15T05:11:08Z
- last_update: 2026-12-15T03:41:08Z

## Done

- Claimed the item. The `sql` item above it depends on `query` (README, `overview.md`: `sql --> query`), which has no code yet, while `query` depends on `core` only. So `query` is the first startable item; `sql` follows.

## Next steps

1. Read `data-access.md`, ADR 0011 and ADR 0026, `docs/glossary.md#relational-algebra-and-sql` and the `pkg-query` agent; list the decisions missing (record them as open questions).
2. Tests first, then the immutable expression tree (relation, attributes, predicates, projection, selection, ordering, limit).
3. Joins, aggregates, grouping, sub-queries, CTE, `INSERT`/`UPDATE`/`DELETE` with `RETURNING`, raw fragments with bound parameters.
4. The database-schema definition (DDL) API.
5. README, website reference, changelog, roadmap tick, reviews.

## Decisions taken (and where they are recorded)

- `query` before `sql`, because of the dependency (this file).

## Doubts and questions for the owner

none yet

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
