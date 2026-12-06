<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `reactor`: stop the whole tree on Windows (docs/roadmap.md, Phase 3)
- status: waiting-owner            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-06T22:00:00Z
- last_update: 2026-12-06T22:15:00Z

## Done

- Step 1: found that luv has no job object API and `hecate-reactor` has no native part. Recorded OQ-158 (options a native job object, b `taskkill /T /F`), conservative default (b).

## Next steps

1. Owner confirms OQ-158 (issue linked from the entry). Then implement (b) tests first (`Process:kill` on Windows, `serve.lua`, delete the workaround of `tools/tests/cli_e2e_test.lua`) or (a) with an ADR.

## Decisions taken (and where they are recorded)

- None: OQ-158 is open; (b) is only the conservative default.

## Doubts and questions for the owner

- OQ-158.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
