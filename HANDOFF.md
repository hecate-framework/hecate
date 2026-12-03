<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `tools`: follow-ups of the `cli` v1 item, to finish before the Phase 3 gate (workflow validation task with actionlint; French pages)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-03T15:54:16Z
- last_update: 2026-12-03T14:24:16Z

## Done

- French pages: five translated (configure-an-application, serve-and-export-the-contract, multi-process-deployment, before-going-to-production, theme-tokens), links added in the French `cli` pages. `reference/configuration-keys` is generated and git-ignored: nothing to translate. check-links ok.

- Task `check-workflows` (actionlint 1.7.7 pinned), test, automation.md, changelog, wired in `ci.yml` static checks. Lint, typecheck ok; verified it catches a bad workflow locally. CI rerun pending (tools tests fail only on pre-existing missing native modules).

- Merged main (the website rewrite of #240 moved and translated the guide): the French pages of this branch were dropped in favour of main's French guide; conflicts of ci.yml, CHANGELOG, automation.md merged by hand (`check-docker` and `check-workflows` both kept). Lint, typecheck, check-workflows, check-links, check-translations ok. Conflict had stopped CI from running.

- CI of the merge failed in `check-workflows` (shellcheck directives not honoured on a script's first line, reproduced locally with shellcheck 0.9.0): directives removed, the task passes `-ignore` for SC2086/SC2129/SC2012. Passes locally.

## Next steps

1. CI of f47f4d0 is green on the three platforms (macOS re-run after a runner-capacity cancellation).
2. Remaining part of the roadmap item (OQ-153): `hecate install` compiles the rocks that need it (`luv` via CMake): the executable carries the Lua headers and libraries; verify on three platforms; clear error naming the missing compiler. Start from the `cli` specification and ADR 0029. Then tick the item, delete HANDOFF.md, mark the PR ready, ask the owner for review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- French glossary has no Configuration section (anchor dropped in two French pages); `http-limits-timeouts-and-tls` has no French page (named in plain text).

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
