<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `tools`: follow-ups of the `cli` v1 item, to finish before the Phase 3 gate (workflow validation task with actionlint; French pages)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-01T08:18:46Z
- last_update: 2026-12-01T06:48:46Z

## Done

- Task `check-workflows` (actionlint 1.7.7 pinned), test, automation.md, changelog, wired in `ci.yml` static checks. Lint, typecheck ok; verified it catches a bad workflow locally. CI rerun pending (tools tests fail only on pre-existing missing native modules).

## Next steps

1. Check CI of the new `check-workflows` step.
2. Translate the six French pages listed in the roadmap item, then replace plain text in French `cli` pages by links.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
