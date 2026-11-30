<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Read-only mirrors (ADR 0017): `split`, `mirrors ensure`, `check-mirrors`, the tag of the `unicode-data` mirror is the Unicode version and not `VERSION` (ADR 0032), `split.yml`; Homebrew tap repository
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-11-30T11:13:50Z
- last_update: 2026-11-30T09:43:50Z

## Done

- `split` task and tests (cfd1fcf). Typecheck, lint, changelog, links, constructs pass; `test tools` shows 2 problems outside split (benchmark_scenario_test, cli_e2e_test: sandbox lacks luv/native build, not verified against main). The 15 SplitTest cases pass.

- `mirrors ensure` (task `mirrors`, `lib/mirrors.lua`, `MirrorsTest`, fake API; `gh api` untested against GitHub). Lint, typecheck, changelog ok; `test tools` shows the same 2 problems.

- `check-mirrors` task (`tools/tasks/check_mirrors.lua`, `CheckMirrorsTest`, 6 cases pass; docs and changelog updated). Lint, typecheck, changelog, links ok. Real GitHub untested.

- OQ-152 (force push of mirror `main`, issue #249) recorded; `split.yml` written (engine `git subtree split`, `MIRRORS_TOKEN` secret, rehearsal without secret and on pull requests); yaml parses, lint, typecheck, changelog, links ok. Workflow itself untested until CI runs it (rehearsal triggers on this PR).

## Next steps

1. Read CI of this push (the `split` rehearsal job, and the Windows `ci` job that failed earlier on `SupervisorTest.test_a_worker_that_stops_reading_its_message_pipe_does_not_stall_the_others`, a kernel test unrelated to mirrors: check whether it is flaky on main).
2. Homebrew tap repository (`homebrew-hecate`; `mirrors ensure` may cover it or not: check ADR 0017).
3. Docs: website/maintainer page if any, roadmap tick only when all parts are done.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

1. A mirror `main` needs a force push (injection commit sits on a split tip whose history changes). Alternative: inject into every commit (slower, SHAs differ from splitsh-lite). Recorded as OQ-152 (#249); the conservative default (force push) is implemented.
2. `split.yml` uses `git subtree split` (same SHAs per spike); pinned `splitsh-lite` build is a follow-up. splitsh-lite options (`--prefix`, `--origin`, `--path`) written from memory, untested; check when pinned in CI.
3. `{{rock}}` for the `actions` package (no rock) reads oddly in the mirror notice.
4. `split` untested on macOS/Windows beyond quoting helpers.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
