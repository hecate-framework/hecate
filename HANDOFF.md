<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `tools`: follow-ups of the `cli` v1 item, to finish before the Phase 3 gate (workflow validation task with actionlint; French pages)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-01T08:11:51Z
- last_update: 2026-12-01T06:41:51Z

## Done

## Next steps

1. Task `check-workflows` (actionlint pinned with sha256 like setup-luals) over `hecate generate workflow` output and `packages/actions/setup/action.yml`; run in CI.
2. Translate the six French pages listed in the roadmap item, then replace plain text in French `cli` pages by links.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
