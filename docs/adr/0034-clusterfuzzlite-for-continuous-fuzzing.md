# 0034 — ClusterFuzzLite runs the fuzz targets in CI and in a nightly batch

- **Status:** Accepted
- **Amended:** 2026-12-31 by the owner, in place, status unchanged: no batch nor pruning run (see "Amendment of 2026-12-31")
- **Date:** 2026-12-10
- **Deciders:** project owner (choice made in chat on 2026-12-10, on pull request #300, after a comparison with OSS-Fuzz; accepted by the owner in chat on 2026-12-10)
- **Packages:** net (first targets), tools and CI; later json and http
- **Related:** [ADR 0021](0021-rust-native-modules.md), the Phase 3 gate (OpenSSF Scorecard finding `Fuzzing`), `packages/net/native/fuzz/README.md`

## Context

The repository already fuzzes: `cargo-fuzz` targets for the TLS module (`feed`, `feed_eof`, `certificates`, `private_key`),
libFuzzer targets in C for `json` (`decode`, `decode_limits`) and `http` (`parse`), run briefly on pull requests that touch
native code (`native.yml`) and for longer every night (`nightly.yml`, `lua tools/run.lua fuzz`). Three things are missing:
the corpus of a run is not kept for the next one, the fuzzing is invisible to the OpenSSF Scorecard (its `Fuzzing` check
recognises OSS-Fuzz, ClusterFuzzLite and a few language-native frameworks, not these jobs), and there is no fuzzing in
the "code change" mode that fuzzes first what a pull request touches.

Third-party code and actions need an ADR (CLAUDE.md, "No new third-party dependency without an ADR").

## Options considered

1. **OSS-Fuzz.** Google's continuous service on its own machines. Needs an application that Google accepts (a young project
   with few users may be refused), a project folder in the `oss-fuzz` repository and a contact with a Google account.
   Long, continuous runs; private reports with a disclosure delay. Nothing to add to this repository's CI.
2. **ClusterFuzzLite.** A GitHub Action (Apache-2.0, Google) that runs the same libFuzzer engines inside this repository's
   CI: on pull requests (code-change mode), on a schedule (batch mode) and for corpus pruning. No admission; the files
   live here. Limited to the time of a GitHub runner job.
3. **Do nothing.** The existing fuzzing stays as is. The Scorecard `Fuzzing` score stays 0.

## Decision

Option 2. The workflows `cflite_pr.yml` (pull requests that touch native code, 300 s), `cflite_batch.yml` (every night,
3600 s) and `cflite_cron.yml` (weekly corpus pruning) use `google/clusterfuzzlite/actions/{build_fuzzers,run_fuzzers}`,
pinned by commit SHA like every action of the repository and kept current by Dependabot's `github-actions` ecosystem.
`.clusterfuzzlite/` holds the project description (`language: rust`), the builder `Dockerfile` (the base image pinned by
digest, the pinned Lua of `tools/bootstrap` built for the link step of the fuzz crates) and `build.sh`, which builds the
`cargo-fuzz` crates it lists.

First slice: the four Rust targets of `net`. The C targets of `json` and `http` need a different build (the C toolchain
of `tools/tasks/fuzz.lua`) and are a follow-up item of the roadmap. `native.yml` and `nightly.yml` stay: they run every
target, C included, and are the reference until the C targets are on ClusterFuzzLite.

The workflows have read-only permissions (`contents: read`), no SARIF upload and no storage repository. Crashes fail the job
and are kept as artifacts; the corpus travels as a workflow artifact. A storage repository (persistent corpus and
coverage reports) needs a second repository and a token secret: the owner decided on 2026-12-10 to do without it; the corpus travels as a workflow artifact.

## Consequences

- Easier: the Scorecard sees the fuzzing; a pull request that touches a fuzzed path is fuzzed first; the nightly run starts
  from the corpus of the previous one.
- Harder: one more third-party action, and the builder and runner images are pulled from `gcr.io/oss-fuzz-base` by the
  action by tag (`:v1`), outside our pinning. CI minutes: about 5 minutes per pull request that touches native code and
  one hour per night.
- No storage repository (owner, 2026-12-10); the C targets are on ClusterFuzzLite too (note below).
- OSS-Fuzz stays possible later, with the same targets and the same `build.sh`.

## Verification

`check-workflows` validates the workflow files; `cflite_pr.yml` runs on the pull requests that touch `.clusterfuzzlite/`,
the workflows or native code, so a broken build fails there. The nightly run reports a crash as a failed job.

## Note (2026-12-13, wording, owner)

The decision is unchanged. The follow-up named in "First slice" is done: `.clusterfuzzlite/build.sh` also builds the C
targets `json:decode`, `json:decode_limits` and `http:parse`, and the job `cflite (pr, address)` builds and runs them.

## Amendment of 2026-12-31 by the owner

Amended by the project owner on 2026-12-31, in place; the status stays Accepted (OQ-199). The workflows `cflite_batch.yml`
and `cflite_cron.yml` are removed: on a public repository they would print a crash of `main` in a log and keep its input as
an artefact, which the rule for security findings forbids ([automation.md](../architecture/automation.md#security-findings)).
This replaces what "Decision", "Consequences" and "Verification" say about batch runs, pruning and a corpus kept from one
run to the next. `cflite_pr.yml` stays, with `cflite_build.yml`, which keeps the fuzzers of `main` for its comparison. The
long fuzzing of `main` is the run of `nightly.yml`, which reports to code scanning.
