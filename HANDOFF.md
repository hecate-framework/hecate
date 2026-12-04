<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `cli`, `tools`: follow-ups of the `cli` v1 item, to finish before the Phase 3 gate (workflow validation task with actionlint; French pages)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-04T02:15:00Z
- last_update: 2026-12-04T00:45:00Z

## Done

- French pages: five translated (configure-an-application, serve-and-export-the-contract, multi-process-deployment, before-going-to-production, theme-tokens), links added in the French `cli` pages. `reference/configuration-keys` is generated and git-ignored: nothing to translate. check-links ok.

- Task `check-workflows` (actionlint 1.7.7 pinned), test, automation.md, changelog, wired in `ci.yml` static checks. Lint, typecheck ok; verified it catches a bad workflow locally. CI rerun pending (tools tests fail only on pre-existing missing native modules).

- Merged main (the website rewrite of #240 moved and translated the guide): the French pages of this branch were dropped in favour of main's French guide; conflicts of ci.yml, CHANGELOG, automation.md merged by hand (`check-docker` and `check-workflows` both kept). Lint, typecheck, check-workflows, check-links, check-translations ok. Conflict had stopped CI from running.

- CI of the merge failed in `check-workflows` (shellcheck directives not honoured on a script's first line, reproduced locally with shellcheck 0.9.0): directives removed, the task passes `-ignore` for SC2086/SC2129/SC2012. Passes locally.

- Missing-compiler diagnosis in `install_dependencies` (`luarocks.compiler_missing`, test, changelog). Lint, typecheck ok.

- Merged main again (CHANGELOG conflict, both sides kept); lint, typecheck, check-changelog, check-links, check-workflows ok. Windows `SupervisorTest...does_not_stall_the_others` failed twice on this PR (flake, not this PR's code; owner notified).

- E2E case for a native rock (`luv`) built by `hecate install` (CI only; unverified locally). Lint ok.

## Next steps

1. Read the CI result of the new `cli_e2e_test` case `test_a_native_rock_builds_through_install_with_the_embedded_headers` on the three platforms (this session cannot build native code; it was written blind). Fix it if it fails (manifest edit, `hecate.lock` name). Then tick the item, delete HANDOFF.md, mark the PR ready, ask the owner for review.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- French glossary has no Configuration section (anchor dropped in two French pages); `http-limits-timeouts-and-tls` has no French page (named in plain text).

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
