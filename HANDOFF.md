<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `tools`, `doc`, `query`, `core`: the complexity annotation (ADR 0035)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-23T11:15:37Z
- last_update: 2026-12-23T09:45:37Z

## Done

- Step 1: rule `complexity_problem` in `tools/lib/annotations.lua` (`scan(source, { complexity = true })`), 9 tests, pilot table `COMPLEXITY_PACKAGES` in `tools/tasks/check_annotations.lua` (EMPTY until the blocks exist: set `core = true, query = true` in the step that writes them; 146 functions lack a block: core 42, query 104). typecheck, lint ok.

- Step 2: `hecate.doc` extracts the block (`split_complexity` in `reference.lua`) and shows a "Complexity" row on function pages and class members; unit test `test_the_complexity_block_is_a_row_...`. doc tests pass (534).

## Next steps

1. Step 2: write the blocks of `core` and `query` (specialist agents), then enable the pilot table.
2. Step 2b: `hecate.doc` "Complexity" row.
3. Step 4: docs, CHANGELOG, tick roadmap.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
