<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `core`, `doc`, `config`, `cli`: one shared sandbox for Lua files that only describe data (owner decision of 2026-11-22).
- status: in-progress
- lock_until: 2026-11-29T23:11:27Z
- last_update: 2026-11-29T21:41:27Z

## Done

## Next steps

1. Tests first for `hecate.core.sandbox` (move the tests of `packages/doc/tests/unit/rockspec_hardening_test.lua`).
2. Add `packages/core/src/hecate/core/sandbox.lua`, export it from `hecate.core`.
3. Switch `doc`, `cli`, `config` to it; delete the two private copies.
4. Docs: configuration.md, ADR 0009 pointer, core README, website reference, CHANGELOG, tick roadmap.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
lua tools/run.lua test core
```
