<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `test`: the repository's own tests run under `hecate.test`, and the bootstrap harness is deleted (docs/roadmap.md, Phase 3)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- owner: session `session_01Mdjhq5jrrKKPR9Dk5KhDo1`, the project owner asked (2026-12-07) that no other relay run continue this pull request while this session does ten more steps.
- lock_until: 2026-12-07T19:02:47Z
- last_update: 2026-12-07T16:02:47Z

## Done

- Hold renewed while OQ-162 was worked on.

- OQ-162 RESOLVED for `json` (owner asked to do it in this PR). Cause (gdb on an unstripped build, macOS crash reports agree, independent review by native-code-reviewer): use of freed memory in `mlua` 0.12.3. A module loaded by Lua starts with the thread of its first `luaopen` as "current thread" and the error branch of a callback reads it again after the callback ended; `hecate.json` loads the encoder on first use, usually in a coroutine that is then collected. Fix: `backend.lua` loads it on a kept thread (`on_a_kept_thread`, also stored as `encoder._loader`). Tests: `encode_internal_error_test`, `encode_loader_thread_test` (fresh process; red 0/8 without the fix, green 8/8 with it), `encode_pairs_coroutine_test`; the `synchronous` mark is gone. Temporary macOS diagnostic removed from `ci.yml` (the crash-report step stays). Follow-ups for the owner in OQ-163 (issue #279): same exposure in `net` TLS and `doc`, a shared helper in `hecate.core`, upstream report (draft in the issue). Also noticed, not fixed: the error raised on this path is an `mlua` userdata, not an error of the framework's hierarchy.

- OQ-162 work (owner asked to do it in this PR, 2026-12-07, with as much CI as needed): step 1 of the recommendation. `encode_pairs_test.lua` is no longer `synchronous` (it runs inside coroutines again, so macOS CI shows whether it still crashes) and `encode_pairs_coroutine_test.lua` (8 tests, one situation each: coroutine of its own, coroutine in a coroutine, chain of 40, iterator that yields, iterator that raises, cycle, many encodes with GC, value object built in an ended coroutine). All pass on Linux (3 runs of the old file too); `sanitize json` is clean but does not cover the Rust code. Next: read the macOS TAP output (the runner flushes after each result, so the test after the last printed `ok` is the one that crashed) and fix the native encoder (`packages/json/native/src/lib.rs`, `protected_call` / `pairs_entries`), then `native-code-reviewer`.

- CI found: the first run of `test-pinned` failed on Ubuntu because the matrix job checkout is shallow (the pinned commit was absent). The task now fetches that one commit (`git fetch --depth=1 origin <sha>`) when it is missing; reproduced and verified on a shallow local clone. The other red `ci-ok` notices of the run were cancellations from quick successive pushes.

- Step 10: the macOS encoder crash is OQ-162 (`docs/open-questions.md`, issue #278, label `oq:research`, `due:phase-3`; template headings checked on the created issue).

- Step 9: user guide `test-an-application` (en and fr, stamped) gets a section on `timeout`, `leaks` and `synchronous`.

- Step 8: the pinned-build CI step: task `test-pinned` (`tools/lib/pinned.lua`, tests first), pin file `tools/pinned-hecate-test` (commit e96c594, the one that deleted the harness), `HECATE_TEST_PINNED_SRC` in the task `test`, Linux step in `ci.yml` after Test, `testing.md` "Self-hosting", catalogue row. Verified: a broken `runner.lua` in the pinned directory fails the run. `packages/test` itself is left out of the pinned run (its tests are about the current sources). Bumping the pin is the owner/next run job; a first release replaces the commit.

- Found while deleting the harness: `examples/bookshelf-traffic/tests/bookshelf_test.lua` called `reactor.run` inside a test, which fails under `hecate.test` (also in a user project with `hecate test`); the harness had hidden it. Fixed with the file own dual-mode pattern.

- Step 7: `tools/harness/` deleted (with `harness_test`, `lib/test_runner`): the task `test` always calls `tools/test_file.lua`; live references updated (docs, agent note, package README/CLAUDE.md, comments, ci.yml); history (ADR 0008, past reviews, roadmap text) left. The dual-mode example tests now take their `hecate.test` branch (`pcall(require, "harness.test")` fails). Remaining before ticking the item: the CI job that runs the suite under a pinned earlier `hecate.test` (and the current checkout), the website tutorial text that describes the harness fallback (`your-first-project`, en and fr, tested example) may be simplified later.

- Step 6: `tools/test_file.lua` takes over the watchdog of the harness (status 124 when no result is written for `HECATE_TEST_TIMEOUT` + 2 s: count hook on the main thread and every coroutine, luv timer for event-loop waits; line recording replaces the hook, noted in the file) because the runner timeout cannot interrupt a test that never suspends. `watchdog_test` and `leaks_test` now drive `test_file.lua` with `hecate.test` cases (watchdog test written first: red = the busy loop hung).

- Merged `main` into the branch (owner request, 2026-12-07; PR 269 and 271 had landed): conflicts only in tests that main extended in harness style (`contract_command_test`, `lockfile_test`, `package_command_test`, `split_test`): took main's version and re-applied the migration; `CHANGELOG.md` keeps both sides. New tests of main in `cli` and `reactor` pass under `hecate.test`.

- Step 5: the repository-only tests of the examples (the 7 tours, hello `docs_build_test` and `workers_test`) run under `hecate.test` and `hecate.test.examples`; they skip themselves outside the repository by looking for `lib.util` (the tools) on the module path instead of `harness.test`. Left as they are, on purpose: the dual-mode files (`bookshelf_test`, `books_test`, `serving_test`, `hello_test`), quoted by the tutorial page `your-first-project` (en and fr): once `tools/harness` is deleted their `pcall(require, "harness.test")` fails and they run under `hecate.test` unchanged.

- Step 4: docs updated: `docs/architecture/testing.md` (Bootstrap harness, coverage, leaks, `synchronous`), `tools/README.md`, `tools/CLAUDE.md` (rule relaxed for `tools/tests` and `tools/test_file.lua`, owner decision 2026-11-16).

- Step 3: `tools/tests` (64 files) run under `hecate.test`; `harness_test.lua` stays on the harness (it tests it, deleted with it). `test_runner_test.lua` builds the name of the harness so it does not match itself; `self.clock` (a commit time) renamed `commit_time` because `clock` is a field of `hecate.test` cases.

- Step 2: `packages/schema/tests/support/prng.lua` puts the seed into the `message` of an error object (assertion failure of `hecate.test`) instead of the harness field `harness_failure`; test updated.

- Ten-step run, step 1: `coverage` task regression found and fixed. After the migration `router` fell to 84.3 % and `schema` to 77.4 % (baseline on `main`: 93.7 and 92.9): `hecate.test` depends on `schema` and `router`, so their top-level code ran at `require("hecate.test")`, before the recorder started. `hecate.test.main` now starts the recorder first (test: modules loaded while a test file loads count). Now core 93.2, reactor 91.0, router 93.9, schema 92.9.

- Owner hold renewed (2026-12-07): ten more steps by this session.

- macOS CI segfault in `json` `encode_pairs_test` under `hecate.test` (coroutine): file marked `synchronous`, finding recorded under "Doubts".

- Fix after CI: five TLS test files (`http` client/server, `net` tls) are skipped locally without `build-native net`, so the run-and-patch script never marked them `synchronous`; CI failed there with "a reactor is already running". Marked, verified with `build-native net`. Lesson: build every native module (`json`, `http`, `doc`, `net`) before migrating a package, and grep for `reactor.run(` in files without `T.synchronous`.

- Step 10: tests of `doc` and `packages/test` migrated, `typecheck` warnings of the migration fixed (non-string assertion messages), `hecate.test.main` loads files outside the reactor (test first). All packages now under `hecate.test`; the only red locally are `cli` `digest_test`/`resolution_test` (3 tests, `digest` rock not installable here, same before). One-off segfault seen in `doc` `markdown_limits_test` during a run with the file wrongly marked synchronous, not reproduced in three runs. Remaining of the item: `tools/tests` and `examples/*/tests` (still harness), coverage and leaks tasks onto `tools/test_file.lua`, the `harness_failure` field of `packages/schema/tests/support/prng.lua`, the pinned-release CI job, relax `tools/CLAUDE.md`, delete `tools/harness/`.

- Step 9: tests of `cli` migrated (6 files `synchronous`). `digest_test` and `resolution_test` (3 tests) need the `digest` rock, not installable in this cloud session (github.com/osch/lua-digest blocked): same failure before the migration, verified only by CI.

- Step 8: tests of `http` migrated (14 files `synchronous`).

- Step 7: tests of `reactor` migrated (24 files `synchronous`).

- Step 6: tests of `schema` and `kernel` migrated (needs `build-native http` locally). Beware `sync.py`: a file that merely contains the word "synchronous" was skipped once; fixed.

- Step 5: tests of `json`, `core` and `net` migrated (net: seven files `synchronous`).

- Step 4: tests of `unicode`, `config` and `log` migrated; files that run a reactor themselves set `T.synchronous = true` (scripts `convert.py`, `sync.py` were run from the session scratchpad: replace `require("harness.test")`/`harness.examples`, finalise, then mark the files that fail with "a reactor is already running").

- Step 3: tests of `container`, `openapi` and `router` migrated (green).

- Owner-hold session, step 2: tests of `unicode-data` and `hecate` migrated to `hecate.test` (script: `require("harness.test")` and `harness.examples` replaced, `return core.finalise(T)`); green with `build-native json`.

- Step 8: `tools/test_file.lua` (entry of `hecate.test.main` for one file) and task `test` picks the runner per file (`harness.test` in the file → harness, else hecate.test); the six `packages/test` unit files that run runners/reactors set `synchronous`; fixed `Runner:run` not restoring `synchronous` after a nested run (test first). `lua tools/run.lua test test` is green.

- Step 7: case field `synchronous` (tests run outside a reactor, no timeout or coroutine-leak check there), tests first in `runner_test.lua`, README, testing.md, changelog.

- Step 6: `hecate.test.main` writes line hits into `HECATE_TEST_COVERAGE` (`<file>.hits`, same format as the harness), tests first. Still to do for coverage: task `coverage` must call the entry point (thresholds stay in `tools/lib/coverage.lua`, no package require).

- Step 5: `hecate.test.examples` (port of `tools/harness/examples.lua` with its comment lexer, tests ported to `examples_runner_test.lua`). The lexer `comment_lines` now exists twice (here and `tools/lib/examples.lua`, used by `check-examples`): tools may not require packages (`tools/CLAUDE.md`), so decide when the harness is deleted (let `check-examples` require the package, or keep both).

- Step 4: runner option `leaks` (libuv handles, `Reactor.open_handles`), `HECATE_TEST_LEAKS` in the entry point, tests first.

- Step 3: `hecate.test.main` (entry point for a file or directory, TAP, `HECATE_TEST_TIMEOUT`, exit codes), tests first (`main_test.lua`).

- Step 2: runner option `timeout` (`Runner`, tests first, README, changelog). Environment note: `lua tools/run.lua test test` needs `eval "$(luarocks path)"` and `build-native json`, else 9 unrelated problems.

- Step 1 (inventory, no code): `hecate.test` already has line coverage with LCOV (`LineCoverage`, runner option `coverage`), `run_parallel`, discovery and `parse_arguments`. Missing: a per-test timeout (`HECATE_TEST_TIMEOUT`; no `timeout` in `packages/test/src`), the env switch of the leak check (`HECATE_TEST_LEAKS`; `Runner` detects leaks but the task `leaks` still drives the harness), the coverage thresholds, the examples runner (`tools/harness/examples.lua`, `-- Prints:` blocks), a command-line entry point, the no-reactor case field. Tasks `test`, `coverage`, `leaks` still call `tools/harness/run_file.lua`.

## Next steps

1. The CI job that runs the whole suite under a pinned earlier release of `hecate.test` and under the current checkout (recorded commit until a release exists; a disagreement is a finding), written and documented (`testing.md`).
2. Then tick the roadmap item (delete `HANDOFF.md`, mark the PR ready) once CI is green on the three platforms.
3. Optional: simplify the dual-mode header of the example tests and the tutorial page that quotes it (en, fr, tested example).

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- OQ-163 (#279): decide the shared loader in `hecate.core`, the same guard for `net` and `doc`, and the upstream `mlua` report.

- (answered: OQ-162, see Done.)

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
