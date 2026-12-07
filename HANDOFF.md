<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `test`: the repository's own tests run under `hecate.test`, and the bootstrap harness is deleted (docs/roadmap.md, Phase 3)
- status: waiting-owner            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-07T20:16:04Z
- last_update: 2026-12-07T20:16:04Z

## Done

- Everything the first part of the item asked for (see the "Delivered" paragraph of the roadmap item): every test runs under `hecate.test` through `tools/test_file.lua`, the harness is deleted, `hecate.test` has the runner options `timeout` and `leaks`, `synchronous`, `hecate.test.main`, `hecate.test.examples`, the CI step `test-pinned`; OQ-162 (native encoder crash) fixed and resolved.
- Owner decision of 2026-12-07: test execution must not rely on `tools/`; whatever the CI does must be possible for a user with Hecate alone. The roadmap item is therefore UNTICKED and seven items were added before the Phase 3 gate (timeout and leaks in the CLI, tests that run one at a time, report formats, say what is running, coverage, module path of several packages, the CI runs `hecate test`). OQ-164 resolved by that decision, OQ-165 opened (stages).

## Next steps

1. The owner decides whether this pull request merges as it is (the item stays unticked and later runs take the new items) or continues here.
2. OQ-165 (stages) and OQ-163 (loader for `mlua` modules) wait for the owner; the items depending on them are in the roadmap.
3. Do not start the new items before the owner has answered which of them go in this pull request.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
