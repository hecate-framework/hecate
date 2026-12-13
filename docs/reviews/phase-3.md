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
| `openapi` | `packages/openapi/src/hecate/openapi/init.lua` and `internal/{components,diff,lint,problem_details}.lua`; `lua tools/run.lua test openapi`: 85 tests, 933 assertions, 0 failed; README alpha with its status row; served endpoint `OpenApiOptions` in `kernel/application.lua`, export hook `Application:contract` (`kernel/contract.lua`). Owner answers of OQ-129 found in code: `name` required on a route (`kernel/route.lua`, `controller.lua` refuse a route without one), `content_optional` (`kernel/input.lua`), shared HTTP status table (`core/status.lua`) and `Problem` (`core/problem.lua`), `tags` with `externalDocs` (`openapi/init.lua`). Not checked yet: the controller-level default `tags` (item says later, optional), OpenAPI document validation against the official schema (`validate-openapi` skips without Python `jsonschema`, runs in CI) | read: delivered; the validation against the official OpenAPI 3.1 schema is confirmed in section 2 (documents of the tests and golden file ok); the controller-level default `tags` is "later, optional" in the item, not due |
| `test` | `packages/test/src/hecate/test/` (runner, `reporters/{console,tap,junit,json_lines,multi}`, `client`, `fixture`, `generate`/`invalid`/`property`, `line_coverage`, `parallel`, `discovery`, `selection`, `settings`); `lua tools/run.lua test test`: 289 tests, 7589 assertions, 0 failed; README alpha ("see Delivered"); guide page `test-an-application` in English and French; package review `docs/reviews/test-review-package.md`. The "Also" points: T2 (a `Request` whose `content` is not a string raises, `http/request.lua:49`), the in-process client uses `hecate.http.serve_request` (OQ-78, `client.lua`), generators and properties with shrinking (`generate.lua`, `property.lua`). The three later items (reporter choice, line coverage thresholds, repository tests under `hecate test`) have their own rows below | read: delivered |
| `doc` (projects, audience) | `packages/doc/src` (33 modules); `lua tools/run.lua test doc`: 523 tests, 18800 assertions, 0 failed (including the new URL checks of the theme script); README alpha, status row names the remaining work. Deferrals of the Phase 1 gate: Windows file-name validation of page ids (`doc/internal/page_id.lua:42`) and NFC through `hecate.unicode` (`page_id.lua:13-23`); `audiences` option (`doc/config.lua:161`); `draft` flag (changelog `feat(doc)`); theme extension points (`logo_path`, colour override file). The two audiences as two sites: `website/user/` and `website/maintainer/`, each `en` and `fr` | read: delivered; the `---@meta` generation for LuaLS from schemas (OQ-96) is `doc/project.lua:418` with `hecate generate meta` (`cli/commands/generate_meta.lua`, `generate_meta_test`), and `llms.txt` / `llms-full.txt` of a project is the option `generate_llms_txt` (`doc/config.lua:50`, tests `site_determinism_test`, `site_hardening_test`, `config_test`) |
| `unicode`, `unicode-data` | `packages/unicode/src/hecate/unicode/`, `packages/unicode-data/src`; `lua tools/run.lua test unicode unicode-data`: 51 tests, 81983 assertions, 0 failed (the conformance file `NormalizationTest.txt`, fetched by `fetch-fixtures unicode-data`); `gen-unicode --check` ok (data identical to the pinned UCD 18.0.0); `check-unicode-version` ok (pinned 18.0.0, latest 18.0.0); READMEs alpha with status rows; ADR 0032 Accepted; `doc` page ids use `hecate.unicode` (`doc/internal/page_id.lua`); nightly job `unicode-version` green in the nightly of 2026-12-09. Carried item (mirror tag of `unicode-data` is the Unicode version) belongs to the release/mirrors rows | read: delivered |
| `cli` v1 and follow-ups | `packages/cli/src/hecate/cli/` (`new`, `install`, `add`, `remove`, `update`, `outdated`, `run`, `serve`, `tests`, `doc`, `contract`, `package`, `doctor`, `completion`, `generate_*`); 35 test files | seen; to read |
| `hecate generate workflow`, `compose`, `systemd`, `meta` | `commands/generate_{workflow,compose,systemd,meta}.lua`; `packages/actions/setup/action.yml` | seen; to read |
| Meta-rock `hecate` | `packages/hecate` (module `hecate.init`, 2 test files); the rockspec depends on exactly the twelve packages of ADR 0005 (config, container, core, http, json, kernel, log, net, openapi, reactor, router, schema); README status row `implemented` is present (the earlier note that it had none was wrong) | read: delivered |
| Docker images | `docker/runtime`, `docker/build` (debian, alpine), `docker/bake.hcl`, `docker/compose/` | seen; images not built here (no Docker daemon) |
| Release automation, mirrors, publication | `.github/workflows/{release,release-prepare,release-tag,publish,split}.yml` | seen; to read |
| Website split and download and dependency pages | `website/user/`, `website/maintainer/` | seen; to read |
| Security tooling added during the gate | ClusterFuzzLite (`cflite_*.yml`, ADR 0034 Proposed), Docker digests (`docker/`) | seen; first CI run to read |

Markers: no `TODO`/`FIXME` in `packages/*/src` (2026-12-10).

Rows added 2026-12-10 for the first ticked items of the phase (same method: read the item, find the evidence, run its tests):

| Roadmap item | Evidence | Status |
|---|---|---|
| Writing style (first item of the phase) | "Writing style" section in `docs/architecture/documentation.md:175`, referenced by the writing rules (line 173); the owner approved the pilot pages before the next item (roadmap order) | read: delivered; whether the website applies it everywhere is the coherence check (section 3) |
| `kernel`: log the answers of the input step | `kernel/input.lua` logs the `422`, `400` and `415` through a `logger` option (method, path without query, status, reason, violation codes, never values; line 144 and 171-173); documented at `map-domain-errors-to-problem-details.md:485` and `log-structured-records.md:323`; `lua tools/run.lua test kernel`: 454 tests, 0 failed. The item names the sections "The 422 of the inputs" and "Where the guard logs", which the page no longer has under those titles (it was restructured into numbered sections) | read: delivered; stale section names in the roadmap text only (deferred: historical wording, nothing to fix in the page) |
| Spikes OQ-13 and OQ-17 | `docs/spikes/OQ-13-standalone-executable.md` (OQ-13 resolved by the owner on 2026-11-14) and `docs/spikes/OQ-17-split-tool.md`; the mirrors and `cli` items that followed are ticked | read: delivered |
| `reactor.random(n)` | `reactor.random = system.random` (`reactor/init.lua:96`) over `uv_random`; used by `http/multipart.lua:404` for the boundaries; no `math.random` in `packages/http/src` | read: delivered; tested in `reactor/tests/unit/system_test.lua` |
| `kernel`, `config`: CORS filter by keys (OQ-136) | `kernel/cors.lua`; the `cors` key in `config/declaration.lua:79`; `kernel/tests/unit/cors_test.lua` | read: delivered |

Rows for the later ticked items (the `cli` items, Docker images, website, meta-rock, mirrors, publication, download and dependency pages, `generate` commands, release automation, the repository's tests under `hecate.test`, the sandbox for data files, the `cli`/`test` follow-ups of 2026-12-07 and the native-module helper) are still to be added.

Rows added 2026-12-10 (third session) for the `cli` and `generate` items:

| Roadmap item | Evidence | Status |
|---|---|---|
| `cli` v1 and its follow-ups (sandbox for data files, stop-the-tree, `serve` tests, macOS target, hardening) | `lua tools/run.lua test cli` (after `build-native json net http doc`): 286 tests, 5340 assertions, 282 passed, 0 failed, 4 errored (`digest` rock download blocked by the cloud allowlist; CI installs it); 20 command modules in `packages/cli/src/hecate/cli/commands/`, 35 unit test files including `serve_test.lua` and `serve_command_test.lua` | tests read: delivered; the macOS target and the Windows stop-the-tree are verified by CI only (row to confirm in check 2) |
| `generate workflow`, `compose`, `systemd`, `meta` | `commands/generate_{workflow,compose,systemd,meta}.lua`, each with a `generate_*_test.lua` in the run above | tests pass: delivered; generated output not yet read against the specification |

Rows added 2026-12-10 (fourth session) for Docker, website and release automation:

| Roadmap item | Evidence | Status |
|---|---|---|
| Docker images | `lua tools/run.lua check-docker`: ok; `docker/{runtime,build}/Dockerfile.{debian,alpine}` start from one `base` stage pinned by manifest-list digest (`Dockerfile.debian:11`); the executable is downloaded with its `.sha256` and verified (`sha256sum -c`, line 27); `docker/bake.hcl` builds the 2 variants x 2 images for amd64 and arm64; `docker/compose/compose.{dev,prod}.yaml`; guide pages `run-with-docker-compose` and `render-the-contract-with-docker-compose`. `docker.yml` ran on this pull request at 0f072de, 8f5f938 and 70a5dc0: success (the digest pins build) | read: delivered; images are built by CI, not here (no Docker daemon); the push to Docker Hub was verified by release `0.1.0rc4-0` (roadmap) |
| Release automation, mirrors, publication | workflows `release.yml`, `release-prepare.yml`, `release-tag.yml`, `publish.yml`, `split.yml` exist; the roadmap records the verification by release `0.1.0rc4-0` (2026-12-09); on this pull request the jobs `binary rocks`, `native modules`, `install (7 distributions)`, `sign` are green at 0f072de | seen; workflows not re-read line by line (owner-gated, verified by a real release) |
| Website split, download and dependency pages | `website/user/en/{guide,reference}` (guide sections start, ship-it, ...), `website/maintainer/en` with `third-party-dependencies.md`, `install-hecate.md`; `check-links` and the website build pass in CI | seen; coherence of the pages is check 3 |

Rows added 2026-12-10 (fifth session) for the repository tests, the sandbox and the native-module helper:

| Roadmap item | Evidence | Status |
|---|---|---|
| The repository's tests run under `hecate.test`; follow-ups of 2026-12-07 (`--timeout`, `--leaks`, `--jobs` with serial files, reporters, running-file names, coverage, workspace module path) | `tools/harness/` is deleted (`ls` fails); `tools/pinned-hecate-test` exists for `test-pinned`; `lua tools/run.lua test core` and `test config` run through `hecate test`: 173 and 134 tests, 0 failed; the reporters are under `packages/test/src/hecate/test/reporters/`, `line_coverage.lua`, `parallel.lua`; the guide page `test-an-application` documents them | read: delivered |
| Shared sandbox for data files (`hecate.core.sandbox`) | `packages/core/src/hecate/core/sandbox.lua`; used by `doc/build.lua`, `doc/licences.lua`, `cli/{luarocks,lockfile,resolution,manifest}.lua` and `config/load.lua`; no `internal/sandbox.lua` left in any package | read: delivered |
| Helper for native modules (`hecate.core.native`, OQ-163) | `packages/core/src/hecate/core/native.lua`, exported by `core/init.lua`; used by `net/tls.lua`, `doc/{markdown,highlight}.lua`, `http/parser.lua` and `json/internal/backend.lua`; tests of `net` and `doc` pass after `build-native` | read: delivered |

Every ticked item of Phase 3 now has a row. Remaining for section 1: the two points to confirm in section 2 (OpenAPI schema validation, `---@meta` generation and project `llms.txt`).

## 2. It works

Partial (2026-12-09, Linux): 22 static gates pass, `typecheck` ok, native builds ok, `lua tools/run.lua test` gave
3866 tests, 4 errored (`digest` rock download blocked by the network allowlist; CI installs it). Rest to do.

CI of `main` (2026-12-10; `ci` of 4f06566, run 48398950571: `ci (ubuntu-latest)`, `ci (macos-latest)` and `ci (windows-latest)` success; `split`, `docs`, `website`, `benchmarks` success): the nightly of 4f06566 failed in `coverage` (`cli/tests/unit/digest_test.lua` errored: the `digest` rock is not installed). This is the defect already fixed on this pull request (273d341, `nightly.yml` installs the rock), so `main` stays red until the pull request merges. Check the first nightly after the merge.

Session of 2026-12-10 (evening), Linux, at the head of the pull request:

- **Examples.** `check-examples` ok (once the git-ignored generated pages of `website/maintainer/` that a local `gen-maintainer-docs` had written were removed: CI never sees them), `check-docs-examples` ok. The nine examples pass their own tests: `hello` 10, `bookshelf-first-project` 4, `bookshelf-validated` 11, `bookshelf-structured` 8, `bookshelf-configured` 10, `bookshelf-traffic` 13, `bookshelf-concurrent` 1, `bookshelf-network` 1, `bookshelf-shipped` 17 tests, 0 failed.
- **Benchmarks.** `bench json/codec` (5 runs) and `bench plaintext --rounds=3` run clean (plaintext at its configured 1000 requests/s: 0 errors, 0 bad responses, latency p50 1.07 ms, p99 about 7 ms). Phase 3 touched one hot path, the `json` backend (OQ-162, `core.require_native`); the repository keeps no earlier `json/codec` figures to compare with (`phase-2-benchmarks.md` has per-call figures of the encoder only), so no regression can be asserted or excluded. Disposition: deferred to the Phase 4 benchmarks item, which must record a `json/codec` baseline and compare head against head from then on.
- **The exit criterion, from a clean directory** (`hecate new demo`, `hecate install`, `hecate serve`, run with the CLI of the checkout). `hecate new` creates the project (12 files). `hecate install` from luarocks.org (`hecate ~> 0.1`) installs `hecate` and its 11 dependencies of `0.1.0rc4-0`, with the binary rocks of `net` and `json`. Two findings: (E1) a CLI run from sources writes `hecate = "~> 0.0"` (its version is a development version), which matches nothing published: expected for a source run, and a release executable writes `~> 0.1`, which luarocks matches against `0.1.0rc4` (checked with `luarocks.core.vers`); (E2) **`hecate serve` then fails with `http_unavailable: module 'hecate.http.native' not found`**: the rocks of `0.1.0rc4` contain no binary rock of `hecate-http`, so a user cannot serve an application from the published release. The release workflow already builds that rock (changelog, `fix(http)`, after `rc4`). Disposition: **open gap for the owner's gate**: the exit criterion ("install, `hecate new`, `hecate serve` in under five minutes on each platform") can only be demonstrated with a release that includes the `hecate-http` binary rock (`0.1.0rc5`, tagging is the owner's); the gate then repeats this run on Linux, macOS and Windows. Until then the gate stays unticked. The lockfile step of `hecate install` needs the `digest` rock, whose source is on github.com (blocked in the cloud session; CI installs it).
- **Full test run, Linux, at the head of the pull request (2026-12-10 evening):** `lua tools/run.lua test`: 3867 tests in 304 suites, 440 011 assertions, 3863 passed, 0 failed, 4 errored: the `digest` rock (`digest_test` load error and three `CliResolutionTest` cases), whose source is on github.com, not reachable from the cloud session. CI installs it and the same tests pass there (`ci` of `main` green on three platforms).
- **The exit criterion with the released `0.1.0rc6`, 2026-12-13 (Linux with the released executable, then the workflow `exit-criterion.yml` on Linux, macOS and Windows from clean runners).** Verified on Linux with a Lua on the PATH: `hecate new` (constraint `~> 0.1`), `hecate install` (25 s, binary rocks of `hecate-json`, `-net` and `-http` picked), `hecate serve`, `GET /health` 200. **Findings of the clean-runner runs, all three platforms:** (1) `hecate install` fails on a machine with no Lua headers of its own: `Failed finding Lua header lua.h` while building `luv`; LuaRocks takes `LUA_INCDIR` from a configuration file only when it finds the header by itself; the end-to-end test of the native rock passed in CI because the bootstrap `lua` on its PATH let LuaRocks find headers. Fixed (`644feb7`): the variables of the project are also given on the command line, and the end-to-end test runs with the executable alone in a directory and a PATH without a Lua (it fails on `0.1.0rc6` and passes with the fix; checked with a built executable on Linux, to be confirmed on macOS and Windows by CI and by the next release). (2) A project made by `hecate new` could not run `hecate test`: it did not declare `hecate-test` (and `hecate-doc`); fixed (`f126cad`). **So `0.1.0rc6` does not meet the exit criterion on a clean machine; the next release candidate has to, and the workflow, started by hand with its tag (`test` = true), is the proof on the three platforms.**
- **OpenAPI documents against the official schema (ADR 0031):** `validate-openapi` with `jsonschema` 4.26.0 (system Python, `HECATE_OPENAPI_VALIDATOR_PYTHON`, `CI=true`): every document of the tests (`.hecate/openapi-validate/*.json`), `golden.json` and `shop.openapi.json` valid against `schema-base/2026-11-05`.

## 3. Coherence

First slice, 2026-12-11 (root documents against the state of the repository):

| Row | Finding | Disposition |
|---|---|---|
| C1 | `README.md` status note said OpenAPI, the test framework and the CLI were "not written yet" (they are delivered in Phase 3, see the catalogue `packages/README.md`) | fixed in this pull request |
| C2 | `CLAUDE.md` said "Phases 0 to 2 of the roadmap, the Phase 2 gate in progress" and listed only part of the packages written | fixed in this pull request |

Second slice, 2026-12-11 (`automation.md` against `lua tools/run.lua --list`, both directions):

| Row | Finding | Disposition |
|---|---|---|
| C3 | every task of `--list` is documented in `automation.md` (compound rows such as `mirrors ensure`, `release prepare` and `release verify` included); two documented names are not tasks: `cli-e2e` (delivered as `cli_e2e_test` in the CI matrix) and `gen-meta` (delivered as `hecate generate meta`), both still marked `P3` | fixed in this pull request (status cells say what was delivered) |
| C4 | the cli roadmap item (OQ-121) asked for `gen-meta` "as a `tools/` task and through the CLI"; only the CLI command exists, and the repository has no application contract for a task to read | conservative reading kept: CLI only; to confirm with the owner when the gate's questions are put (not blocking) |

Third slice, 2026-12-11 (status line of the 32 package READMEs against the ticked roadmap items):

| Row | Finding | Disposition |
|---|---|---|
| C5 | the 32 `Status` cells agree with the roadmap: delivered packages say alpha, implemented or in progress; the 14 undelivered ones say specified or planned | no change needed |

Fourth slice, 2026-12-11 (`llms.txt` and the rockspecs against the repository):

| Row | Finding | Disposition |
|---|---|---|
| C6 | the hand-written "Website pages" section of `llms.txt` linked 34 pages under `website/en/`, a layout that no longer exists (the sites are `website/user/` and `website/maintainer/`); every link was dead and `check-links` did not see it because the file is outside its scope | fixed in this pull request (links point to `website/user/en/guide/...`; the two maintainer pages to `website/maintainer/en/...`); a check of `llms.txt` links is a candidate for `check-links` (deferred, noted in HANDOFF) |
| C7 | `gen-rockspecs` drifted from the README summaries (openapi, reactor, test), and the reactor tagline (276 characters) exceeded the 255 limit of `check-rockspecs` | fixed: reactor tagline shortened, rockspecs regenerated, `check-rockspecs` ok |

Fifth slice, 2026-12-12 (French pages):

| Row | Finding | Disposition |
|---|---|---|
| C8 | `check-translations` is ok (every French page has an English source and a current `source_hash`); no English page lacks a French one. `--missing` reported 65 pages because of an off-by-one in its path (`tools/tasks/check_translations.lua`) | fixed in this pull request; a fixture test of `--missing` is deferred (minor tooling) |

Sixth slice, 2026-12-13 (`http-and-routing.md` "Implemented surface" against the code):

| Row | Finding | Disposition |
|---|---|---|
| C9 | every method named for `Server`, `Request`, `Router` and `Application` exists in `packages/{http,router,kernel}/src`; the error reasons `ambiguous_route` and `unknown_dependency` are raised where the specification says; `read_json()` is on the client `Response`, not on `Client` (the specification line lists it under `Client`, read as "the client's responses"). `check-boundaries`, `check-adr-index`, `check-glossary`, `check-package-structure` ok | no change needed |
| C10 | `schemas-and-contracts.md` (functions of the Types section, violation codes), `container.md` and `configuration.md` (every backticked function name) against `packages/{schema,container,config}/src`: every name and code exists; `refine` is absent on purpose (OQ-97, stated in the specification) | no change needed |
| C11 | `networking.md`, `logging.md` and `testing.md` (every backticked function, class and error name of `net`, `log` and `test`) against `packages/{net,log,test}/src`: every name exists (`net.connect`, `connect_pipe`, `connect_tls`, `listen`, `listen_pipe`, `bind_udp`, `resolve`, `tls.*`, `BufferedReader/Writer`, `TlsError`, `EndOfStreamError`, `log.bind`, `Secret`, `DEFAULT_REDACT`, `set_default`, `severity_code`, `test.generate`, `generate_invalid`, `check_property`, `run_parallel`, `LineCoverage`, `boot`); `test.parametrise` is absent on purpose (the specification says so: `Case.test_parameters`) | no change needed |
| C12 | `cli-and-packaging.md` command table against `hecate --help` and `packages/cli/src/hecate/cli/commands/`: 10 documented commands do not exist (`audit`, `repl`, `check`, `format`, `routes`, `migrate`, `generate <kind> <name>`, `publish`, `toolchain`, `self update`), only `audit` said "planned", and no roadmap item scheduled any of them | fixed: the specification lists what is implemented and what is not; deferred to a new Phase 5 roadmap item (`migrate` to Phase 4 `migration`, `toolchain` stays later per the owner direction of 2026-11-24) |

Seventh slice, 2026-12-13 (`documentation.md` and ADRs 0001-0017, read by report-only agents, each finding verified against the files before use):

| Row | Finding | Disposition |
|---|---|---|
| C13 | ADRs 0001-0017 (about 55 decisions: Lua 5.5 in every rockspec, `luv` required only by `reactor`, the frozen spelling of `hecate.core`, the monorepo split, the standard edition of the meta-rock, the CLI and doc decisions) agree with the repository. One defect: the index `docs/adr/README.md` listed ADR 0027 twice (once out of order); `check-adr-index` did not see it. Informational: ADR 0008 still describes the bootstrap harness `tools/harness/`, which is gone, as "until Phase 3": historical, no change | fixed: the duplicate row is removed and `check-adr-index` now refuses a file listed twice |
| C14 | `documentation.md` (about 70 claims: tasks, defaults, option names, limits, renamed options, drafts, search and Mermaid files) agrees with `packages/doc`, `hecate doc build` and the tasks, except four statements: `rocks_tree_dir` is a key of `licences_page` and not a top-level option; the `doc` section of the manifest and `hecate doc build` already exist (the text said "will hold"); the reference is still built by `bin/build.lua` for the Hecate website (and `hecate doc build` is for projects), with more flags than the sample shows; the search script is about 200 lines, not 150 | fixed in `documentation.md` |
| C15 | `documentation.md` said every page states the Hecate version, and `website/CLAUDE.md` says no page does (one version exists, the documentation will be versioned as a whole) | fixed: `documentation.md` follows `website/CLAUDE.md` |

Eighth slice, 2026-12-13 (ADRs 0018-0034, about 63 decisions checked by a report-only agent; the findings below were verified in the files before use):

| Row | Finding | Disposition |
|---|---|---|
| C16 | 0019, 0020, 0023-0027, 0029-0031 and 0033 agree with the repository (pins, unmodified vendored libraries, the layering of `query`/`sql`, the supervisor and strategies, the pip hashes of the OpenAPI validator, Mermaid's SHA-256). Disagreements: **ADR 0018** forbids public `nil, message` returns and promises a lint rule: the rule is absent and 88 places return `nil, reason` (OQ-170); **ADR 0028 and 0029**: the notices of what the executable links are not in `THIRD_PARTY_NOTICES` and the release archive carries no licence text, and `hecate-cli` lacks the `digest` dependency (OQ-171); four ADR texts are outdated: 0021 (toolchain pin, `cargo-deny`), 0032 (the meta-rock does not bring `hecate-unicode-data`), 0034 (C targets now on ClusterFuzzLite), 0022 (Pagefind and wasm had no roadmap item: added in Phase 5) (OQ-172) | OQ-170 opened for the owner ([#311](https://github.com/hecate-framework/hecate/issues/311)); OQ-171 fixed (the notices of the executable now travel with it) and OQ-172 fixed (a dated note on each of the four ADRs, statuses unchanged), both on the owner's word, 2026-12-13; roadmap item added for Pagefind |

Check 3 is complete: C1-C16 have a disposition.

## 4. Safe content (OQ-111)

First slice, 2026-12-10 (the packages of the phase: `openapi`, `test`, `doc`, `unicode`, `unicode-data`, `cli`, and the Docker and workflow files):

- **Canary tests.** `packages/kernel/tests/integration/safe_content_canary_test.lua` (error, log fields, configuration secret, refused inputs) and the canary cases of `config` (`declaration_schema_test`, `kernel/configuration_schema_test`) and `doc` (`site_hardening_test`, `project_secrets_test`) exist and run in the full test run. Phase 3 added no new way for a request value to reach a log: `grep` of `log`/`logger` calls in `cli`, `doc`, `openapi`, `test` and `unicode` finds none (these packages print or return values, they do not log requests).
- **`cli`.** `hecate package` leaves secret-looking files out (`.env*`, `.pem`, `.key`, `.p12`, `.pfx`, `.jks`, names with `secret`, `password` or `credential`, `id_*`, `.netrc`: `commands/package.lua:21-33`, test `package_command_test`, "secret_looking_files_of_config_stay_out_of_the_archive"); the generated `.gitignore` keeps secrets and archives out (`new_command_test`); `generate compose`, `workflow` and `systemd` write no secret value (no `password` or `secrets.` literal in the generators; the systemd unit references an `EnvironmentFile`).
- **`doc`.** generated sites never contain a project secret (`project_secrets_test`); the theme script now checks the URLs it reads from the page (CodeQL `js/xss-through-dom`, fixed in this pull request, `e695382`).
- **Production checklist** (`website/user/en/guide/make-it-serious/before-going-to-production.md`) checked against what the phase added: the contract served on purpose, secrets, redaction, access log and limits are covered; **gap S1: the CORS filter (OQ-136, delivered by this phase) had no item. Fixed** (item added in section 7, English and French, `check-translations` ok). The deployment files (`generate systemd`, `compose`, Docker images) have their own pages in `ship-it/`: to read in the coherence check.
- **Error messages of `cli` that quote untrusted text** (2026-12-13). Found by reading the places that print text from outside: the manifest (`rocks_servers` entries are quoted when they are not `https://`), the output of LuaRocks, git refs and arguments. Two defects, both reproduced by a failing test first and fixed in one place, `app.lua`: (1) a terminal escape sequence in a quoted value (title change, screen clearing) reached the terminal raw; it now shows as `\x1b...` (a line feed and a tab stay); (2) the credentials of a URL (`https://user:token@host/`) in a message were printed; they are replaced by `***` (`https://***@host/`), on standard error and in the `--json` error. Both apply to every error line of every command (usage errors, `print_error`, a raised error). Output that is not an error (reports, `contract diff` listing names from a document under review) is not filtered: it is the content the command was asked for, and `--json` escapes it.
- **Canary through `hecate serve`** (2026-12-13, rc6 project, `0.1.0rc6` rocks): an environment variable that holds an invalid value for a configuration key (`HECATE_SERVER__WORKERS=CANARY-s3cr3t-123`) makes `hecate serve` fail with `server.workers: the value matches none of the alternatives [union] (environment variable HECATE_SERVER__WORKERS)`: the name of the variable, never the value. The canary tests of `kernel` (`safe_content_canary_test`) cover the log fields and the error bodies.

## 5. Open questions

The questions of `docs/open-questions.md` that block Phase 4 or that carry the label `due:phase-3` (read on 2026-12-10, from the file and its 21 open mirror issues). The relay decides none of them: the issue labelled `needs-decision` ([#302](https://github.com/hecate-framework/hecate/issues/302)) asks the owner. Recommendations are proposals.

| Question | Context | Recommendation |
|---|---|---|
| OQ-18 ORM pattern (spike, then owner decision) — **decided 2026-12-10: follow the recommendation** | ADR 0011 (Data Mapper with Unit of Work) is `Proposed`. The roadmap makes the spike the first item of Phase 4 and requires its report to the owner before any `orm` work. | Keep the order of the roadmap: run the spike as the first Phase 4 item, decide on its report. Not a reason to hold the Phase 3 tick. |
| OQ-45 where hashing and key derivation for database authentication live — **resolved 2026-12-10: follow the recommendation** (`docs/open-questions.md`, Resolved) | Owner direction of 2026-11-14 is recorded (`security` uses `luasodium`, ADR 0030, the drivers must not depend on `security`; the `digest` rock is for the CLI only, ADR 0028). Still open: SCRAM-SHA-256 needs PBKDF2, which libsodium lacks; MD5 and SHA-1 methods (legacy PostgreSQL `md5`, MySQL `mysql_native_password`, MongoDB SCRAM-SHA-1) too. Needed before the `postgresql` item. | Drivers call `luasodium` directly for SHA-256 and HMAC. For PBKDF2, write it in Lua over the HMAC-SHA-256 of `luasodium` (it is a loop of HMACs; no extra rock, no extra ADR; measure at 4096 iterations before accepting). Leave the MD5 and SHA-1 methods unsupported, and say so in the driver READMEs. |
| OQ-66 `reactor.run_process` buffers the whole output of a child | A Phase 3 consumer exists: `cli` calls `run_process` at 15 places (`runner.lua`, `internal/project_process.lua`, `commands/doctor.lua`, `commands/package.lua`, ...). A child that writes without end exhausts memory. | Decide now: an option `max_output` per stream, with a conservative default of a few MiB, killing the child and raising `IoError`. Small change, test first. |
| OQ-74 the HTTP client does no address filtering (SSRF) | The README tells the caller to check. The Phase 3 `cli` does not use the HTTP client (no `hecate.http` client call in `packages/cli/src`). | A `connect` option on the client, as the entry recommends, before `0.1.0` final. Defer past the gate, with the owner's acknowledgement. |
| OQ-71, OQ-72 `http` client and form parser choices taken conservatively | Each was implemented with the most conservative behaviour and documented. | Confirm them as final (a decision, no code), or list the ones to change. |
| OQ-84 `router` review candidates | None blocking; the French guide page lacks the table "Differences from the standards". | Defer to the first release after `0.1.0`; the table is a `translator-fr` item. |
| OQ-34 `doc` theme assets and third-party material | Font licence confirmations (SIL OFL files name no Reserved Font Name), the sync procedure for the brand files, `build.copy_directories` for the assets in the rock. | Owner confirms the licences and the brand sync procedure. Point (5) is a defect, not a question: the packed `hecate-doc` rock holds no theme asset (new roadmap item "the rock `hecate-doc` ships its theme assets"). |

Other open `due:phase-3` entries do not belong to what this phase delivered. The `due:none` entries are known limitations or conservative choices of Phases 1 and 2 (OQ-25 to OQ-47, OQ-65, OQ-67, OQ-110, OQ-161) and stay recorded.

## 6. Findings and disposition

| Finding | Disposition |
|---|---|
| Nightly `coverage` job lacked the `digest` rock | fixed (`fix(ci)`) |
| macOS `sanitize` job: ASan stripped `DYLD_INSERT_LIBRARIES` | fixed (`strip_env=0`, roadmap item ticked) |
| Stale header comment in `openapi/init.lua` | fixed |
| Production checklist had no CORS item (S1) | fixed (`before-going-to-production.md`, English and French) |
| Published `0.1.0rc4` has no binary rock of `hecate-http`: `hecate serve` of a new project fails (E2) | open gap: the exit criterion needs a release with that rock (`0.1.0rc5`, the owner tags); then repeat the run on three platforms |
| No `json/codec` baseline to compare Phase 3's backend change with | deferred to the Phase 4 benchmarks item |

### Reviewer wave of 2026-12-10 (terminology, API, security, tests; report-only agents, findings verified before use)

| Review | Finding | Disposition |
|---|---|---|
| Terminology | T1-T6: "hooks" for lifecycle methods (`test/case.lua:11`, `runner.lua:251`), "task" for the computation runner (13 `---@field run` in `cli`, `outdated.lua:36`, `install.lua:24`), "grace timeout" (compose template, example and guide), "project settings" (`openapi/README.md:3`) | fixed (`docs(terminology)`); the compose example, its template and the guide agree again (`check-docs-examples`, `generate_compose_test`) |
| Terminology | T7-T11: "settings" instead of "configuration" in the English guide (122 occurrences in 33 files; the French pages say "réglage" throughout), and nits T12-T17 (`RunSettings`, `ErrorExpectation`, "hook", "script") | deferred to the roadmap item "terminology pass of the website" (below); the nits need a glossary decision |
| API | A1 `packages/doc/README.md` called `hecate doc build` pending | fixed |
| API | A2 `hecate test --json`: the review said it replaces `--reporter`; running it showed the opposite defect: **the flag was ignored** (the command read `options.json`, the global flag is `arguments.json`), against `reference/cli.md` ("every command accepts `--json`") | fixed, test first (`test_command_test`); `--json` with `--reporter` is now refused (exit 2) |
| API | A3 `contract diff old new --file=x` ignored `--file` | fixed, test first (`contract_command_test`) |
| API | A4-A10, A11-A21 (`--output` meaning file or directory, `reporter` or `reporters`, `run_parallel` default jobs, two argument parsers, `--audience` not validated, `doc build --json` lacks `sites`, error levels and constructors, `@async` on `fun` fields, `SelectOptions` name clash, help placeholders and defaults, `--min-coverage` without `--coverage`, `--workers` validation) | deferred to the roadmap item "API consistency of the Phase 3 commands" (below); A20 and A21 are suspected and must be reproduced first |
| Security | S1 `split.yml`: a manual run from any branch held the mirrors App token with that branch's tooling | fixed: the token steps run only for `main` and release tags (`TRUSTED_REF`); S14 (values interpolated in scripts) fixed in the same file |
| Security | S2 `rustup` fetched by `sh` without a checksum, S3 binary rocks uploaded without attestation check, S10 API key in an argument, S11 signing secrets in job-level `env`, S13 `.sha256` from the same origin as the archive, S16 `curl` without `--proto` | fixed: S2 `rustup-init` 1.28.2 pinned by sha256 per host (`tools/ci/release-linux-build.sh`); S3 `release.yml` attests the binary rocks and `publish.yml` runs `gh attestation verify --signer-workflow` on each before `luarocks upload`; S10 the key is written by the shell to the upload configuration of LuaRocks, no `--api-key` in an argument list (`release.lua`, test updated); S11 the signing secrets and the API key are in the environment of the step that needs them; S13 `docker.yml` takes the expected checksum from `tools/ci/docker-asset-sha256.sh` (provenance verified, build argument `HECATE_SHA256`, required by the four Dockerfiles), not from the `.sha256` of the release; S16 `--proto '=https' --tlsv1.2` in `bootstrap.sh` and the Dockerfiles. These workflows run on a tag only: first exercised by the next release candidate |
| Security | S4 `install --frozen` builds before it verifies the digests, S5 `rocks_servers` accepts `http://`, S7 `..` in a `rock_manifest`, S9 `hecate package` writes `RELEASE` through a symlink and applies the secret denylist to `config/` only, S12 compiled files outside the lock digest (documented), S17 `%` on Windows (documented) | fixed in the item "install and package hardening" (2026-12-13): S4 says it verifies after the build (a check before is not possible, LuaRocks builds while it downloads), S5 was already refused by the manifest, S7, S9 and S17 fixed with tests; S12 stays documented |
| Security | S6 the data-file sandbox counts VM instructions only (one C call is never interrupted; reproduced), S8 exponential `diff` on a chain of `$ref` (suspected), S15 generated workflow references the setup action by tag until the first release | S6 recorded: ADR 0009 states the sandbox is not a security boundary; S8 reproduced (16 levels: 2.1 s, doubling per level) and fixed in `openapi` diff (2026-12-13); S15 is the documented placeholder |
| Tests | Q1 the compose example drifted from its template | fixed (same commit as T3) |
| Tests | Q11 `unicode-data` skips silently when its inputs are missing | not a gap: the job `gen-unicode --check` of `ci.yml:574` runs the same comparison after `fetch-fixtures`; Q12 the official OpenAPI schema test skips locally: `validate-openapi` ran green here (section 2) and CI runs it with `CI=true` |
| Tests | Q2-Q10, Q13-Q17: coverage of `cli` `project_environment` (34%), `doctor` (44%), `completion` (48%), `doc`/`contract` commands, `digest` (61%), `doc` `html` (52%) and `safe_write` (71%, security-relevant); no property tests for `openapi` diff laws and `unicode` normalisation; the compose guard that passes vacuously outside the monorepo; 0-assertion example tests; real-clock polling in `serve_command_test` | deferred to the roadmap item "test gaps of the Phase 3 packages" (below). Measured line coverage of `src/`: openapi 88.3%, test 90.9%, doc 91.5%, unicode 94.3%, unicode-data 99.9%, cli 85.8% (agent measurement) |
| Gate (OQ-34) | `hecate-doc` rock has no theme assets: a site built from the installed rock has no CSS, fonts or scripts (found while answering OQ-34: `unzip -l` of the packed rock lists no `theme/assets` file; `theme.assets_directory()` then lacks `theme.css`) | open gap: new roadmap item before the gate ("the rock `hecate-doc` ships its theme assets") |
