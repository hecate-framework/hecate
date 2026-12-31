<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `tools`, CI: where security findings are shown and what they block (owner, 2026-12-28)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-31T09:58:30Z
- last_update: 2026-12-31T08:28:30Z

## Done

- Step 1: the rule written in `docs/architecture/automation.md` ("Security findings", with the state of each tool) and `SECURITY.md`.
- Step 2: `check-findings` task (tests in `tools/tests/findings_test.lua`), `tools/ci/rust-findings.sh`, `security.yml` split into the pull request gate and the report job. Tried locally on the four crates; the report job and the SARIF upload run only on `main`, so they are unverified until the merge.
- CI of step 2 on the pull request: the new `rust dependencies` gate ran and passed (four crates). The macOS `ci` job got no runner once (capacity) and was re-run.
- Step 3: release gate on open serious alerts (`check-findings --alerts`, `release.yml`). Runs only on a tag: unverified until a release.
- Step 4 (aea69a3): fuzzing (`fuzz --base`, `--report`, `native.yml`, `nightly.yml`). Both modes tried locally with a fake fuzzer. The base build and comparison run on this pull request; the report and SARIF upload run only on `main`, so they are unverified until the merge.
- CI of f73a682: green (the fuzz targets of the base were built and compared, about 3 more minutes in `fuzz (short) build`); only the macOS `sanitize` job was cancelled (runner loss).
- Step 5 (ad177fc): sanitizers (`sanitize --base`, `--report`, `native.yml`). Tried locally with GCC on a planted undefined behaviour (both modes, introduced and old). Clang, macOS and the SARIF upload are unverified locally (the upload runs only on `main`).
- Step 6 (48e2c0e): Trivy (`docker.yml`) writes SARIF to code scanning and prints nothing. Runs only when a release is published or by hand: unverified.
- Step 7 (cb09dad): ClusterFuzzLite: `cflite_build.yml` (unverified until `main` has a build). Batch and prune runs: OQ-199 (#379), owner.
- CI of 86963ae: `ci-ok` green; `sanitize` green with GCC and Clang on Linux, `cflite (pr, address)` green. `sanitize (macos-latest, clang)` got no runner four times (capacity): the new code has never run on macOS.
- Step 8 (2026-12-29): security review of the whole diff, six findings fixed, tests first: a base fuzzer that cannot run excuses nothing; no fuzzer output off pull requests; advisory ID in the identity of a `cargo deny` finding; no write token on disk in the `fuzz` jobs; a finding without a function is always introduced; UBSan stops the C fuzzers (`UBSAN_OPTIONS` at run time). `test tools`: only the two `cli_e2e_test` failures of this environment (`hecate.http.native` not built). Not verified: the UBSan halt with a real libFuzzer (no runtime in the cloud image).
- CI of 87fcb0e: `ci-ok` green, with `ci`, `build` and `sanitize` green on macOS (first run of the new code there). `binary rocks (macos-latest)` (release workflow, not touched here) got no runner.

- Step 9 (2026-12-30): merged `main` (the `mysql` binding; conflicts in `security.yml`, `CHANGELOG.md`, `automation.md`). The new crate is covered by the glob of `rust-findings.sh`. typecheck, lint, check-workflows, adr-index, changelog, links, versions ok; `test tools`: only the two known `cli_e2e_test` failures.

- CI of 1eccb37: green on the three platforms (the macOS `ci` job got no runner once and was re-run).

- Step 10 (2026-12-30): merged `main` (the `sqlite` binding, same three conflicts). The new crate is covered by the glob of `rust-findings.sh`. typecheck, lint, check-workflows, adr-index, changelog, links, versions ok; `test tools`: only the two known `cli_e2e_test` failures.

- CI of f4ef5a7: green (the macOS `ci` and `sanitize` jobs got no runner once and were re-run).

- Step 11 (2026-12-31, owner decisions): OQ-198 confirmed as implemented; OQ-199 option A (`cflite_batch.yml`, `cflite_cron.yml` removed, ADR 0034 amended). The PR body gets the closing keywords for #378 and #379.

- Step 12 (2026-12-31): #387 is merged; merged `main` (conflict in `docs/open-questions.md`: both sets of rows kept).

## Next steps

1. Wait for a green CI, then tick the roadmap item, delete this file, mark the pull request ready and ask for review.

## Decisions taken (and where they are recorded)

- "Serious" is `high` or `critical` severity, or level `error` without a severity (automation.md; confirmed, OQ-198).
- `cargo deny -f sarif` exits 0 with errors: the gate reads the results. A finding is identified by rule and crate version, so an update of a crate to another affected version counts as introduced.
- OQ-195 to OQ-197 are used on the branch of #356: the next number is OQ-198.

## Doubts and questions for the owner

- Repository settings the rule relies on, only the owner can set them: code scanning with notifications of new alerts, and the failure threshold of the CodeQL check on pull requests.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
# cargo-deny 0.20.2 and cargo-audit 0.22.2 built into spikes/security-tools/
cargo install --locked cargo-deny --version 0.20.2 --root spikes/security-tools
cargo-deny -f sarif check   # from the crate directory
cargo-audit audit --format sarif
```
