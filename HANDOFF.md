<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `orm`: data mapper, unit of work, identity map, associations, repositories (OQ-18 decided: Data Mapper, ADR 0011 Accepted; OQ-173 entity declaration; OQ-99 lazy associations with `Schema:represent`).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-20T20:11:00Z
- last_update: 2026-12-20T18:41:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` and `hecate.query` are not merged yet. Merged `origin/main`.

## Next steps

1. Read data-access.md, ADR 0011, packages/orm README, OQ-173 (issue #351); plan the steps (entity declaration, unit of work, identity map, repositories, associations), tests first.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
