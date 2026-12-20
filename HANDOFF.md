<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `orm`: data mapper, unit of work, identity map, associations, repositories (OQ-18 decided: Data Mapper, ADR 0011 Accepted; OQ-173 entity declaration; OQ-99 lazy associations with `Schema:represent`).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-20T20:18:16Z
- last_update: 2026-12-20T18:48:16Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` and `hecate.query` are not merged yet. Merged `origin/main`.

- Step 1: entity metadata (`orm.Entity`, `orm.entity`, `orm.of`, `Metadata`), 5 tests; lint, typecheck, boundaries ok. Test setup: `eval "$(luarocks path)"; lua tools/run.lua build-native json net`.

## Next steps

1. Step 2: unit of work (one pooled connection, `<close>`-able, empty flush opens no transaction), identity map, change tracking (snapshot of attributes), ordered flush for insert/update/delete over `FakeDriver`.
2. Step 3: repositories (`find`, `find_by`, `where` with `hecate.query` selections), then associations (`belongs_to`, `has_one`, `has_many`, `many_to_many`), `with` eager loading, lazy loading through the unit of work, N+1 warning, `Schema:represent` (OQ-99).
3. README, guide page (en, fr), examples, CHANGELOG, benchmark, roadmap tick; integration tests per driver.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
