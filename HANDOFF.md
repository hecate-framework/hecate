<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `tools`, `doc`, `query`, `core`: the complexity annotation (ADR 0035)
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-23T11:03:17Z
- last_update: 2026-12-23T10:03:17Z

## Done

- Step 1: rule `complexity_problem` in `tools/lib/annotations.lua` (`scan(source, { complexity = true })`), 9 tests, pilot table `COMPLEXITY_PACKAGES` in `tools/tasks/check_annotations.lua` (EMPTY until the blocks exist: set `core = true, query = true` in the step that writes them; 146 functions lack a block: core 42, query 104). typecheck, lint ok.

- Step 2: `hecate.doc` extracts the block (`split_complexity` in `reference.lua`) and shows a "Complexity" row on function pages and class members; unit test `test_the_complexity_block_is_a_row_...`. doc tests pass (534).

- Step 3: blocks of `core` (37) and `query` (104) by the specialists, pilot table enabled (`core`, `query`), coding-standards item 9a, CHANGELOG, terminology review (one fix). typecheck, lint, check-annotations, query/core/doc tests ok (2 cli e2e tests fail only here: `hecate.http.native` not built).

## Next steps

1. Read CI of the head on the three platforms; fix failures.
2. When green: delete `HANDOFF.md`, tick the roadmap item, mark ready for review, ask the owner for review (never merge).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
