<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `reactor`: stop the whole tree on Windows (docs/roadmap.md, Phase 3)
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-07T00:00:00Z
- last_update: 2026-12-06T22:15:00Z

## Done

- Step 1: found that luv has no job object API and `hecate-reactor` has no native part. Recorded OQ-158 (options a native job object, b `taskkill /T /F`), conservative default (b).

- Step 2: owner chose (b). `Process:kill` runs `taskkill /T /F` on Windows (tests first, Unix stand-in with pkill), README, changelog, roadmap note. The e2e `taskkill` stays (it ends the supervisor from outside).

## Next steps

1. Read the Windows job of CI (the code path is verified on Linux only). When green: delete HANDOFF.md, tick the roadmap item, close issue #272 with the PR link, mark the PR ready, ask for review.

## Decisions taken (and where they are recorded)

- OQ-158: owner chose option (b) on 2026-12-06 (recorded in docs/open-questions.md and the roadmap).

## Doubts and questions for the owner

- OQ-158.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
