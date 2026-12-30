<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sqlite`: C binding executed on the libuv thread pool.
- status: waiting-ci
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-24T23:10:00Z
- last_update: 2026-12-30T23:30:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet.
- Step 1: vendored SQLite 3.55.0, C binding `hecate.sqlite.native`, 21 unit tests, `build-native sqlite` (commit e7f175b). OQ-182 recorded (issue #350).

- Step 2: synchronous driver `packages/sqlite/src/hecate/sqlite/init.lua`, conformance suite and 21 driver tests, rockspec modules, README, CHANGELOG, OQ-182 point 5 (setup: `eval "$(luarocks path)"`, `build-native json sqlite`).
- Step 3: CI of d314ffb failed on the three platforms at `check-versions` (no `version` field in `hecate.sqlite`); added `version = "0.1.0"`; local gates (versions, boundaries, rockspecs, structure, changelog, glossary, links, licenses, lint, typecheck) ok.

- Step 4: guide page `use-sqlite.md` (en, fr stamped), two tested examples (`hecate.sqlite.connect`, `Connection.transaction`), SQLite row of the third-party page (en regenerated, fr stamped). Gates ok locally: typecheck, lint, check-examples, check-docs-examples, check-translations, check-links.

- Step 5 (2026-12-20): the PR was `dirty` against `main` (that is why `ci.yml` did not run); merged `origin/main`, resolved `docs/open-questions.md` (kept both OQ-173 rows: `query` #325 and `orm` #351 collide on the number, to renumber when #324 merges) and `docs/roadmap.md`. typecheck, adr-index, changelog, links, versions ok.

- Step 6 (2026-12-20, resumed): CI of b9914e8 failed: markdownlint MD056 (OQ-182 row lacked its Blocks cell, added) and `gen-catalogue --check` (`packages/README.md` regenerated).

- Step 7 (2026-12-20, resumed): CI of 1ee052a failed on the three platforms in `Test`: `ci.yml` never built `hecate.sqlite.native` (all native tests failed with `module not found`). Added the `sqlite_native` plan output (`needs sqlite`), POSIX and Windows build steps and the check in "Verify the native modules" (no cache: the amalgamation builds in about a minute). `build-native sqlite` and typecheck ok locally; `test sqlite` not runnable in this container (no `luv`), CI is the check.

- CI of 09d0b45 green on the three platforms (2026-12-20). Remaining work needs the owner: OQ-182 (offload design, reactor change).

- Step 8 (2026-12-23): PR was `dirty` again after #340 merged; merged `origin/main` (CHANGELOG, open-questions conflicts: kept all rows, OQ-185 added). adr-index, changelog, versions ok. Typecheck warning from the merged `query` types fixed (`query.from(items):selection(...)` in `driver_test.lua`). Check the new CI runs.

- Step 9 (2026-12-23, resumed): CI of 3cacdfd failed in `SqliteDriverTest.test_expression_trees_are_translated_and_run` (`query.relation` takes an options table, not a list; also the attribute is `name`). Fixed; typecheck, lint ok (`test sqlite` not runnable here: no `luv`). Check the new CI runs.

- Step 10 (2026-12-23, resumed): CI of 76bfd71: ubuntu and windows green; the macOS jobs (`ci`, `native` sanitize, `release` build) were cancelled after ~15 min with no failing step (runner loss). Re-ran the failed jobs. Check the new runs.

- Step 11 (2026-12-23, resumed 21:40Z): CI of 363b9f7: every job green except the macOS `ci` and `release` jobs, cancelled again after ~15 min with no runner assigned (runner loss, no failing step). Re-ran the failed jobs of both runs. Check the new runs; if macOS is cancelled a third time, tell the owner (GitHub runner issue, not code).

- Step 12 (2026-12-24, resumed): PR `dirty` again after the orm merge; merged `origin/main` (CHANGELOG conflict: kept both sides). gen-catalogue, changelog, adr-index, versions, typecheck ok. OQ-173 appears twice on `main` already (query and orm, #351): not mine to renumber. Check the new CI runs.

- Step 13 (2026-12-24 15:45Z, resumed): CI of 09094c1: everything green except the macOS `ci` and `release` jobs, cancelled after ~15 min with no failing step (third time: runner loss, not code). Re-ran the failed jobs of both runs. If macOS is cancelled again, it is a GitHub runner issue for the owner.

- Step 14 (2026-12-24 18:45Z, resumed): CI of 20a03d3: all green except macOS `ci` and `sanitize`, cancelled again (runner loss). Re-ran the failed jobs of runs 51617069991 and 51617070015. If macOS is cancelled once more, it is a GitHub runner issue for the owner.

- Step 15 (2026-12-24 21:50Z, resumed): CI of beeaec0: `ci-ok` and every required job green on the three platforms; only the macOS `sanitize` job (run 51645915359) was cancelled again after 15 min (fourth time, runner loss, no failing step). Not re-run again: owner to re-run it or accept it (GitHub runner issue, not code). Nothing else is left without the owner (OQ-182).

- Step 16 (2026-12-29, owner request): merged `main` (postgresql and mysql now bind Rust libraries, ADR 0037; kept both sides in `ci.yml`, CHANGELOG, THIRD_PARTY_NOTICES, regenerated the third-party pages). Benchmark `packages/sqlite/benchmarks/bulk.lua`; `statement:rows` (a whole result in one call, +30 to 44 % rows/s) and the `max_rows` option; findings of the native-code review fixed (NUL in text or path refused, flags range, out-of-memory on text and blob raises). 49 tests, sanitize, typecheck, lint ok. OQ-182 points 6 (implementation against ADR 0037, with measurements) and 7 added.

- Step 17 (2026-12-30, owner decision: rusqlite): the C binding and the vendored amalgamation are removed; `hecate.sqlite` now binds `rusqlite` 0.44 (bundled) in `packages/sqlite/native` on one worker thread per connection, woken through a loopback socket accepted with `hecate.net` (like `hecate.mysql`). ADR 0038 (Proposed), OQ-182 rewritten, CI/release/nightly/security/Dependabot wiring, licences, docs en/fr. Native-code review findings fixed (flags reach the shipped build, busy-wait cancellable, nodelete on Linux, last_insert_id, DEFENSIVE). 73 tests, leaks, clippy, fmt, typecheck, all gates ok locally. macOS and Windows: only CI can tell (new build steps, `set K=V &&` env on Windows in build_native.lua). Check the new CI runs.

- Step 18 (2026-12-31, owner: point queries too slow): a thread hop costs ~40 us on this VM (measured with a std-only ping-pong), the query ~3 us. Short read-only statements (first word SELECT/VALUES/WITH, `sqlite3_stmt_readonly`, no PRAGMA, at most 256 rows and 64 KiB) now run inline on the Lua thread with a 250 us budget (progress handler), no lock wait, and fall back to the worker when interrupted, busy or too big; writes never run inline. Option `inline = false` turns it off. Point queries 13 000 to ~135 000 per second; 135 tests (driver suite runs in both modes), leaks, clippy, fmt, typecheck, gates ok. New: rusqlite feature `hooks`. Check the new CI runs.

- Step 19 (2026-12-30, owner answers): ADR 0038 Accepted, OQ-182 resolved (moved to Resolved), the declared column type is reported (`column_decltype`). Waiting for CI on the three platforms; then: delete this file, tick the roadmap item, mark the pull request ready, ask for review.

## Next steps

1. Check the CI runs of the head on the three platforms. If green: delete this file, tick the `sqlite` roadmap item, mark the pull request ready for review, ask the owner for review (never merge).

## Decisions taken (and where they are recorded)

- Serialized threading, `SQLITE_OMIT_LOAD_EXTENSION`, `SQLITE_DQS=0`, foreign keys off by default, version pinned by hand: OQ-182.

## Doubts and questions for the owner

- OQ-182 (issue #350): offload design and build choices.
- `test tools`: 2 failures in `cli_e2e_test` (health-check curl, `hecate.http.native` not built) seen in the cloud session; probably environment, not checked.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
