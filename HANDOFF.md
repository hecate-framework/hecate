<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `migration`: versioned, reversible migrations, CLI integration.
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-20T19:52:02Z
- last_update: 2026-12-20T18:22:02Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet. Merged `origin/main`.

- Step 1: runner, checksum, errors, 12 unit tests on `FakeDriver`; lint, typecheck, boundaries, rockspecs ok. Test setup: `eval "$(luarocks path)"; lua tools/run.lua build-native json net`.

## Next steps

1. Step 2: README, guide page, examples, CHANGELOG, CLI integration notes (`hecate migrate*` belongs to `cli`: record as a follow-up), roadmap tick.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- The relation column is `migration_name` (`name` clashes with a member of a `query` relation). Directory scanning and `hecate migrate*` are left to `cli` (migration may not depend on the reactor): to record as a roadmap follow-up.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
