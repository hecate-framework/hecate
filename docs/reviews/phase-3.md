# Phase 3 gate report

Work in progress (pull request 300, branch `claude/relay-phase-3-gate`). Date of the first slice: 2026-12-10, Linux
(Ubuntu 24.04 x86_64, Lua 5.5). The report is written row by row as the checks proceed, so that an interruption
loses nothing. The gate stays unticked until every row has a disposition (see `HANDOFF.md`).

Scope: completeness (section 1), it works (section 2), coherence (section 3), safe content (section 4, OQ-111),
open questions (section 5), findings with their disposition (section 6).

## 1. Completeness

Method: each ticked item of "Phase 3" in `docs/roadmap.md` is read against its evidence. Status column:
**seen** = the files named exist at the paths given (checked 2026-12-10); **to read** = the item still has to be read
against its specification and the definition of done.

| Roadmap item | Evidence | Status |
|---|---|---|
| `openapi` | `packages/openapi/src/hecate/openapi/init.lua` and `internal/{components,diff,lint,problem_details}.lua`; `lua tools/run.lua test openapi`: 85 tests, 933 assertions, 0 failed; README alpha with its status row; served endpoint `OpenApiOptions` in `kernel/application.lua`, export hook `Application:contract` (`kernel/contract.lua`). Owner answers of OQ-129 found in code: `name` required on a route (`kernel/route.lua`, `controller.lua` refuse a route without one), `content_optional` (`kernel/input.lua`), shared HTTP status table (`core/status.lua`) and `Problem` (`core/problem.lua`), `tags` with `externalDocs` (`openapi/init.lua`). Not checked yet: the controller-level default `tags` (item says later, optional), OpenAPI document validation against the official schema (`validate-openapi` skips without Python `jsonschema`, runs in CI) | read: delivered; two points to confirm in section 2 |
| `test` | `packages/test/src/hecate/test/` (runner, `reporters/{console,tap,junit,json_lines,multi}`, `client`, `fixture`, `generate`/`invalid`/`property`, `line_coverage`, `parallel`, `discovery`, `selection`, `settings`); `lua tools/run.lua test test`: 289 tests, 7589 assertions, 0 failed; README alpha ("see Delivered"); guide page `test-an-application` in English and French; package review `docs/reviews/test-review-package.md`. The "Also" points: T2 (a `Request` whose `content` is not a string raises, `http/request.lua:49`), the in-process client uses `hecate.http.serve_request` (OQ-78, `client.lua`), generators and properties with shrinking (`generate.lua`, `property.lua`). The three later items (reporter choice, line coverage thresholds, repository tests under `hecate test`) have their own rows below | read: delivered |
| `doc` (projects, audience) | `packages/doc/src` (33 modules), 38 test files; README alpha | seen; to read |
| `unicode`, `unicode-data` | `packages/unicode/src/hecate/unicode/`, `packages/unicode-data/src`; `lua tools/run.lua test unicode unicode-data`: 51 tests, 81983 assertions, 0 failed (the conformance file `NormalizationTest.txt`, fetched by `fetch-fixtures unicode-data`); `gen-unicode --check` ok (data identical to the pinned UCD 18.0.0); `check-unicode-version` ok (pinned 18.0.0, latest 18.0.0); READMEs alpha with status rows; ADR 0032 Accepted; `doc` page ids use `hecate.unicode` (`doc/internal/page_id.lua`); nightly job `unicode-version` green in the nightly of 2026-12-09. Carried item (mirror tag of `unicode-data` is the Unicode version) belongs to the release/mirrors rows | read: delivered |
| `cli` v1 and follow-ups | `packages/cli/src/hecate/cli/` (`new`, `install`, `add`, `remove`, `update`, `outdated`, `run`, `serve`, `tests`, `doc`, `contract`, `package`, `doctor`, `completion`, `generate_*`); 35 test files | seen; to read |
| `hecate generate workflow`, `compose`, `systemd`, `meta` | `commands/generate_{workflow,compose,systemd,meta}.lua`; `packages/actions/setup/action.yml` | seen; to read |
| Meta-rock `hecate` | `packages/hecate` (1 module, 2 tests) | seen; to read (README has no `\| Status \|` row in the usual form) |
| Docker images | `docker/runtime`, `docker/build` (debian, alpine), `docker/bake.hcl`, `docker/compose/` | seen; images not built here (no Docker daemon) |
| Release automation, mirrors, publication | `.github/workflows/{release,release-prepare,release-tag,publish,split}.yml` | seen; to read |
| Website split and download and dependency pages | `website/user/`, `website/maintainer/` | seen; to read |
| Security tooling added during the gate | ClusterFuzzLite (`cflite_*.yml`, ADR 0034 Proposed), Docker digests (`docker/`) | seen; first CI run to read |

Markers: no `TODO`/`FIXME` in `packages/*/src` (2026-12-10).

Rows for the remaining ticked items (writing style, `kernel` input-step log, CORS filter, `reactor.random`, spikes
OQ-13 and OQ-17, sandbox for data files, and the `cli`/`test` follow-ups of 2026-12-07) are still to be added.

## 2. It works

Partial (2026-12-09, Linux): 22 static gates pass, `typecheck` ok, native builds ok, `lua tools/run.lua test` gave
3866 tests, 4 errored (`digest` rock download blocked by the network allowlist; CI installs it). Rest to do.

## 3. Coherence, 4. Safe content, 5. Open questions

Not started.

## 6. Findings and disposition

| Finding | Disposition |
|---|---|
| Nightly `coverage` job lacked the `digest` rock | fixed (`fix(ci)`) |
| macOS `sanitize` job: ASan stripped `DYLD_INSERT_LIBRARIES` | fixed (`strip_env=0`, roadmap item ticked) |
| Stale header comment in `openapi/init.lua` | fixed |
