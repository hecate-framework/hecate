<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `test`: the repository's own tests run under `hecate.test`, and the bootstrap harness is deleted (docs/roadmap.md, Phase 3)
- status: waiting-owner           <!-- in-progress | waiting-ci | waiting-owner -->
- owner: session `session_01Mdjhq5jrrKKPR9Dk5KhDo1`, the project owner asked (2026-12-07) that the gaps of the self-hosting item be closed in this pull request by this session; no other run continues it meanwhile.
- lock_until: 2026-12-07T23:17:23Z
- last_update: 2026-12-07T21:05:00Z

## Done

- Everything the first part of the item asked for (see the "Delivered" paragraph of the roadmap item): every test runs under `hecate.test` through `tools/test_file.lua`, the harness is deleted, `hecate.test` has the runner options `timeout` and `leaks`, `synchronous`, `hecate.test.main`, `hecate.test.examples`, the CI step `test-pinned`; OQ-162 (native encoder crash) fixed and resolved.
- Owner decision of 2026-12-07: test execution must not rely on `tools/`; whatever the CI does must be possible for a user with Hecate alone. The roadmap item is therefore UNTICKED and seven items were added before the Phase 3 gate (timeout and leaks in the CLI, tests that run one at a time, report formats, say what is running, coverage, module path of several packages, the CI runs `hecate test`). OQ-164 resolved by that decision, OQ-165 opened (stages).
- Steps 1 to 5 are done and pushed (timeout/leaks in workers, reporters by name, coverage with LCOV and thresholds, stages, workers recording from process start, `hecate test` calling `hecate.test.main.execute` with the `test` section of the manifest and `--timeout --leaks --reporter --announce --coverage --coverage-source --min-coverage`). `module_path` entries with `*` are expanded by the CLI; native module directories (`.hecate/rocks`, `spikes/rocks`) are NOT yet a setting: step 6 needs one (`native_path`, or the CLI keeps adding `lua_modules` only).

- Step 6 done: CI (Linux, macOS, Windows) green on `8d66cad` with `hecate test` in the Test step and the nightly jobs; the old runner, pool, coverage and leaks tasks are deleted; the task `test` stays as an alias of `hecate test`. Roadmap items ticked. The pull request stays a draft for the owner to review; remove this file before merging.

## Next steps

Owner, 2026-12-07: close the gaps in this pull request. Order (one verified, pushed step each; the six roadmap items before the Phase 3 gate):

1. (done) `run_parallel` forwards `timeout` and `leaks` to its workers (today: unknown option).
2. (done) Reporter selection (`--reporter console|tap|junit|json[:file]`, repeatable) and the console naming each file as it starts.
3. (done) Coverage from the command line: LCOV file, include pattern, thresholds (`--min-coverage [pattern=]percent`), merged across workers.
4. (done) Stages (OQ-165, option A as recommended; mark the OQ "implemented per recommendation, owner to confirm").
5. (done) One entry point: `hecate test` calls `hecate.test.main`; flags, env defaults, `hecate.project.lua` `test` section, extra module paths for several packages.
6. The CI runs `hecate test` (root project file, `ci.yml`, nightly, `test-pinned`); delete `tools/test_file.lua`, `tools/lib/pool.lua`, the tasks `test`, `coverage`, `leaks`; verify on the three platforms; docs, changelog; tick the roadmap items and the item of the tests.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
