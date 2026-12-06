<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `test`: the repository's own tests run under `hecate.test`, and the bootstrap harness is deleted (docs/roadmap.md, Phase 3)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-06T21:41:06Z
- last_update: 2026-12-06T20:11:06Z

## Done

## Next steps

1. Step 1: inventory what `tools/harness/test.lua` has that `hecate.test` lacks (timeout, leaks, coverage LCOV and thresholds, examples runner, CLI entry point, run_parallel), then write tests first for each.
2. Step 2: case field that runs a case's tests outside a reactor.
3. Then items (2) to (5) of the roadmap item, package by package in layer order.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
