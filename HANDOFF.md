<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `orm`: data mapper, unit of work, identity map, associations, repositories (OQ-18 decided: Data Mapper, ADR 0011 Accepted; OQ-173 entity declaration; OQ-99 lazy associations with `Schema:represent`).
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-23T05:30:00Z
- last_update: 2026-12-23T03:55:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` and `hecate.query` are not merged yet. Merged `origin/main`.

- Step 1: entity metadata (`orm.Entity`, `orm.entity`, `orm.of`, `Metadata`), 5 tests; lint, typecheck, boundaries ok. Test setup: `eval "$(luarocks path)"; lua tools/run.lua build-native json net`.
- Step 2: `orm.UnitOfWork` (lazy pooled connection, identity map, snapshot change tracking, ordered insert/update/delete in one transaction, rollback restores state, empty commit opens nothing), 10 tests on `FakeDriver` (dialect `postgresql`). Generated key from `RETURNING` when the descriptor says so, else `last_insert_id` (single key). No dependency ordering between entities yet (comes with associations).
- Step 3: `orm.Repository` (`where`, `all`, `find`, `find_by`, `find_one_by`, order/limit/offset; identity map answers `find` first; derivable) and `uow:repository(Class)`, 5 tests; typecheck, lint, boundaries ok.

- Step 4a (2026-12-21): associations declared in `orm.entity { associations = ... }` (`belongs_to`, `has_one`, `has_many`, `many_to_many` through a link relation; target a class or a function; checked against the target at first use by `Metadata:association`), loader `loading.lua` (one query per association and level, dotted paths `"orders.items"`, identity map respected), `UnitOfWork:load`/`is_loaded`, `Repository` option `with`. 28 tests pass, typecheck, lint, boundaries, rockspecs ok. Test setup: `eval "$(luarocks path)"; lua tools/run.lua build-native json net`.

- Tried to merge `origin/main` (2026-12-21, after #324 merged): conflicts in CHANGELOG, `data-access.md` and `open-questions.md` resolve cleanly, but the `query` that landed on main changed its API (`query.relation(name, attributes)` returns an attribute namespace, not a node), so `hecate.sql` (#331) fails 6 tests and typecheck, and `orm` 15 tests. Merge undone here. The fix belongs to #331 (the base of this stack): once #331 has merged main and adapted, merge `claude/relay-sql` into this branch, then adapt `orm` (`Metadata` calls `query.relation(name, nil, options)`, and `Repository`/`loading` call `relation:attribute`, `relation:selection`). Also renumber nothing: OQ-173 (#351) is the orm entry on main.

- Resumed 2026-12-22 (01:10Z): merged `origin/main` (sql and query are merged). Ported `orm` to the merged `query`: `query.relation(name, { database_schema, attribute_names })` gives a namespace, attributes are `relation[name]`, queries start at `query.from(relation)`, statements take the namespace. 28 tests, typecheck, lint, boundaries ok. Check the new CI runs.

- Resumed 2026-12-22 (12:40Z): the ubuntu CI failure of c7ce0f8 is `cli_e2e_test` (2 failures, health check, unrelated to `orm`; same as seen on the sqlite branch). Step 4b: N+1 detector in `UnitOfWork` (option `n_plus_one`, warning `orm.n_plus_one`, 4 tests), `Metadata:representation()` (1 test), `hecate-log` dependency (rockspec, README), OQ-189 (issue #362: transparent lazy loading, detector default), CHANGELOG. 33 tests, typecheck, lint, boundaries, rockspecs ok.

- Resumed 2026-12-22 (15:45Z): CI of b7564c2 failed at `check-annotations` (the doc block of `Metadata:attribute` ended up above `representation`); moved back. check-annotations, typecheck, lint ok.

- Step 5 (2026-12-22): README, guide page `use-orm.md` (en, fr stamped, under guide/handle-real-traffic), two tested examples (`packages/orm/examples`, `examples_test.lua`). typecheck, lint, check-examples, docs-examples, translations, links, glossary, annotations, changelog ok.

- Resumed 2026-12-22 (18:40Z): CI of f2f30d1 failed only in `cli_e2e_test` (ubuntu): `plan` built `hecate.http.native` only when http was affected, but `tools/tests` always runs and serves a project. `ci.yml` now sets `http_native=true` on every run (same reasoning as json). macOS was cancelled, windows green. Check the new CI runs.

- Resumed 2026-12-23 (00:45Z): macOS CI of 21ae939 was cancelled by the runner (not a failure). (b) `log` added to `packages/orm/CLAUDE.md`; (d) generated keys cleared after a failed commit (test). (a) and (c) recorded as OQ-190 (issue #363). 39 tests, typecheck, lint ok.

- Resumed 2026-12-23 (03:45Z): micro-benchmark `packages/orm/benchmarks/unit-of-work.lua` (`bench orm/unit-of-work`; inserts ~8.8k/s, updates ~9.5k/s on the fake driver), README, CHANGELOG.

## Next steps

1. Check CI on three platforms (macOS was cancelled by the runner on 8328de3 twice; re-check). When green: tick the `orm` roadmap item, delete `HANDOFF.md`, mark ready, ask the owner for review.
2. Integration tests per real driver belong to the item `Example: crud` (drivers not merged yet); say so in the review request.

## Review (2026-12-22)

- Security review and pkg-orm review done: F1 (bounded names), F2 (length-prefixed identity keys), F5 (path limits, type checks) fixed with tests; F3/F4 documented as known limits.
- Open, for the owner: OQ-190 (#363): (a) no reactor scope accessor, (c) `query.node.show` not exported. (b) and (d) fixed.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
