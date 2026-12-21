<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `orm`: data mapper, unit of work, identity map, associations, repositories (OQ-18 decided: Data Mapper, ADR 0011 Accepted; OQ-173 entity declaration; OQ-99 lazy associations with `Schema:represent`).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-21T09:18:00Z
- last_update: 2026-12-21T07:48:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` and `hecate.query` are not merged yet. Merged `origin/main`.

- Step 1: entity metadata (`orm.Entity`, `orm.entity`, `orm.of`, `Metadata`), 5 tests; lint, typecheck, boundaries ok. Test setup: `eval "$(luarocks path)"; lua tools/run.lua build-native json net`.
- Step 2: `orm.UnitOfWork` (lazy pooled connection, identity map, snapshot change tracking, ordered insert/update/delete in one transaction, rollback restores state, empty commit opens nothing), 10 tests on `FakeDriver` (dialect `postgresql`). Generated key from `RETURNING` when the descriptor says so, else `last_insert_id` (single key). No dependency ordering between entities yet (comes with associations).
- Step 3: `orm.Repository` (`where`, `all`, `find`, `find_by`, `find_one_by`, order/limit/offset; identity map answers `find` first; derivable) and `uow:repository(Class)`, 5 tests; typecheck, lint, boundaries ok.

- Step 4a (2026-12-21): associations declared in `orm.entity { associations = ... }` (`belongs_to`, `has_one`, `has_many`, `many_to_many` through a link relation; target a class or a function; checked against the target at first use by `Metadata:association`), loader `loading.lua` (one query per association and level, dotted paths `"orders.items"`, identity map respected), `UnitOfWork:load`/`is_loaded`, `Repository` option `with`. 28 tests pass, typecheck, lint, boundaries, rockspecs ok. Test setup: `eval "$(luarocks path)"; lua tools/run.lua build-native json net`.

## Next steps

1. Step 4b: N+1 warning (log in development when `load` is called one entity at a time repeatedly for one association), `Schema:represent` for entities (OQ-99). Transparent lazy loading through `__index` is NOT done: `load` is explicit; record as an open question (OQ for the owner) with the conservative default.
2. README, guide page (en, fr), examples, CHANGELOG, benchmark, roadmap tick; integration tests per driver.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
