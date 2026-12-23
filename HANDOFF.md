<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `tools`, `doc`, `query`, `core`: the complexity annotation (ADR 0035)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-23T11:11:29Z
- last_update: 2026-12-23T09:41:29Z

## Done

## Next steps

1. Step 1: the `check-annotations` rule (grammar, pilot table `query`, `core`), tests first.
2. Step 2: `hecate.doc` "Complexity" row.
3. Step 3: blocks of `query`, then `core`.
4. Step 4: docs, CHANGELOG, tick roadmap.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
