# Handoff

- roadmap_item: **Phase 3 gate**: verification of the phase, as described in [Phase gates](docs/roadmap.md#phase-gates).
- status: done
- lock_until: 2026-12-14T20:15:00Z
- last_update: 2026-12-14T18:45:00Z

## Done

- 2026-12-14 (twenty-seventh session, owner-driven): OQ-170 done by conformance (three forms `_name`, `name`, `try_name`; the `lint` rule exists), `@async` on `fun` fields in `cli`, `test`, `http` and `kernel`, UDP truncation and loss specified and tested (OQ-42 (8)), owner answers recorded (OQ-25, 29-32, 34, 42, 43, 47, 158); verdict written in `docs/reviews/phase-3.md` section 7; the Phase 3 gate is ticked. The owner merges pull request 300.

- 2026-12-14 (twenty-sixth session, relay run): API-consistency item ticked (A20 reproduced, not a defect; A21 already validated; `@async` on `fun` fields done in all five packages); review row A4-A21 updated. `await-in-sync` stays off (separate item). Left on the gate: check 3/4 tails, the final clean pass on three platforms, then tick.

- 2026-12-14 (twenty-fifth session, relay run): `@async` on `fun` fields in `http` (serve_request, Server action, ContentStream pull, multipart.build) and `kernel` (Filter.handle/next, Action alias, dispatcher, input, problems.guard, route action, application); typecheck ok, http tests 444 pass (needs `build-native http`; kernel tests need `build-native json`). Remaining packages: `test`, `cli`.
- 2026-12-14 (twenty-fourth session, 2): `@async` on `fun` fields in `doc` (FileSystem methods, `Site:emit` write, build `write`, `init` build/generate/load fields); typecheck ok, doc tests 532 pass (needs `build-native doc`). Remaining packages: `cli`, `test`, `http`, `kernel`. Note: `await-in-sync` is not enabled in `.luarc.json`, so typecheck does not flag callers; enabling it is an open choice (record in the review if taken).
- 2026-12-14 (twenty-fourth session, relay run): exit-criterion run on `0.1.0rc8-0` passes on Linux, macOS and Windows (run 49288636086, `test` = true); recorded in the review (section 2, row E2 closed). Left: `@async` on `fun` fields (API item, package by package with `typecheck`), then check 3/4 tails and the final clean pass.
- 2026-12-14 (twenty-third session, relay run): test gaps, `doc` command: the program of the real `generate` (`doc_command.PROGRAM`) now tested in a child interpreter with a stand-in `hecate.doc` (application of the project built and passed; absent module leaves it out); cli doc tests 10 pass, typecheck ok. The test-gaps item is complete; left on the gate: `@async` on `fun` fields (API item, package by package with `typecheck`), then the rc8 Windows install (#316, own pull request), the exit-criterion run on Windows, final clean pass.
- 2026-12-14 (twenty-second session, relay run): test gaps: the real dependencies of the `contract` commands (reactor fs, real child process, JSON codec) now tested; typecheck ok (cli: 305+1 tests, only the 4 `digest` errors). Left in the test-gaps item: the `doc` command branches; then API consistency leftovers.
- 2026-12-14 (twenty-first session, relay run): test gaps: the virtual clock of `serve_command_test` was already done (48d1910); `digest` backend glue now tested with a stand-in rock (`digest_test.lua`; cannot load locally without the real rock, CI runs it; logic checked standalone; typecheck ok). Left in the test-gaps item: `doc`/`contract` command branches; then API consistency leftovers (`--output` meaning, error levels, constructor shapes, `@async` on `fun` fields).
- 2026-12-14 (twentieth session, relay run): an `examples_test` and tested examples for `openapi`, `doc` and `cli` (tests: openapi 92, doc 532, cli 305 with only the 4 `digest` errors; check-examples, typecheck ok). rc7 release still waits for the owner's approval. Left in the test-gaps item: `digest` backends, `doc`/`contract` command branches, the virtual clock in `serve_command_test`. Fresh container: `eval "$(luarocks path)"` and `lua tools/run.lua build-native json net http doc` before `test`.
- 2026-12-13 (nineteenth session, relay run): test gaps, `doctor` real probes and the `completion` / `__complete` commands now tested (cli: 298 tests, only the 4 `digest`-rock errors of this container). `rc7` is tagged; its `release` run waits for the owner's approval (environment gate), so the exit-criterion run on `rc7` cannot start yet. `project_environment` real fs and `directories_of` tested too. Left in the test-gaps item: `digest` backends, `doc`/`contract` command branches (coverage 43/66, 121/171), at least one example per `examples_test`, the virtual clock in `serve_command_test`.
- 2026-12-13 (eighteenth session, owner-requested batch of steps on the gate): housekeeping (OQ-168, OQ-84, OQ-71 resolved; safe-open ticked; file response helper added to Phase 4); public dependency page (user Reference EN/FR, thank-you, download page link, `third_party_components.lua` + completeness check); terminology pass of the guide ("settings" -> configuration/key/option, 38 pages, via the terminology-reviewer agent, verified); tests (`safe_write`, `html.escape` property, `openapi` diff laws, compose drift guard); C fuzz targets on ClusterFuzzLite (cflite pr job green); API: `doc build` validates `--audience` and lists `sites`, `SelectOptions` renamed, help shows option values. Not done: terminology nits T12-T17 and glossary decisions (owner), API rows `--output` meaning (made explicit in help only), `reporter`/`reporters`, `run_parallel` jobs default, `parse_arguments` vs `settings.parse`, error levels and constructor shapes, `@async` on `fun` fields; test gaps left: `serve_command_test` virtual clock; check 3 coherence tail, check 4 tail, the rc6 exit-criterion run, the final clean-checkout pass.
- 2026-12-13 (seventeenth session, relay run): supply-chain item, rows S2 (`rustup-init` 1.28.2 pinned by sha256 per host in `tools/ci/release-linux-build.sh`, hashes checked against static.rust-lang.org), S3 (`release.yml` attests the binary rocks of `binary-rocks` and `binary-rocks-linux`; `publish.yml` runs `gh attestation verify --signer-workflow` on each before `luarocks upload`), S10 (key written by the shell to LuaRocks' `upload_config.lua`, no `--api-key` in argv; test updated), S11 (signing secrets and `LUAROCKS_API_KEY` moved to the step env), S16 (`--proto '=https' --tlsv1.2` in `bootstrap.sh`). typecheck, lint, check-docker, check-versions ok; `ReleaseTest` 32 pass. S13 done too (`tools/ci/docker-asset-sha256.sh`, `HECATE_SHA256` build arg in the four Dockerfiles, bake and `docker.yml`); review row, changelog, roadmap item ticked. Next item in the proposed order: API consistency (rows A4-A21; reproduce A20 and A21 first). Not verifiable here: the workflows run only on a tag (CI of the PR checks YAML only).
- 2026-12-13 (sixteenth session): rc6 published (publish run succeeded, binary rocks step ok). Owner decisions recorded in the roadmap: OQ-168 option 2 (`reactor.fs` safe open), OQ-84 tests + French table (no caps), complete public dependency page. `http` client: no default `max_content` (962acd7). Open for the owner: resolved path on `Match`, `allow_field`, `route`/`routes` names, option style.
- 2026-12-13 (sixteenth session, 2): merged main (rc6 release) into the branch; `reactor.fs.resolve_within` / `read_file_within` (OQ-168, 4e87925); `Match.allow_field` removed and `strict_trailing_slash` (78d38d2, b1b0ff3); router properties (afff520). Still to do before the gate: complete public dependency page, C fuzz targets, supply chain of the release, API consistency, test gaps, terminology pass (`setting`), response helper for files (after OQ-168), rc6 exit-criterion run, owner answers on the resolved path and `route`/`routes` names.

- 2026-12-13 (fifteenth session, 3): S8 reproduced (16 levels: 2.1 s, doubling per level) and fixed in `openapi` diff (clean-pair memo + 5000-change cap, tests); the roadmap item "install and package hardening" is ticked (S4 documented as after-build, S5 already in place, S7, S9, S17, S8). The phase-3 review rows S4-S9, S17 still say "deferred": update their disposition. Next item in the proposed order: supply chain of the release.

- 2026-12-13 (fifteenth session, 2): S7 (`rock_manifest` entry outside the rock refused) and S9 (RELEASE link removed first and removed when tar cannot start, denylist and links on `src/` too; `lua_modules/` whole) with tests, English and French reference. S17 done too (`project_environment.check_project_path`, unit test; Windows behaviour itself is verified by CI only). Left of the item: S8 (reproduce exponential `contract diff` on a `$ref` chain and memoise if real), then tick the item.

- 2026-12-13 (fifteenth session): item "install and package hardening", rows S5 (already in place: manifest refuses `http://`) and S4 (`--frozen` verifies after the build: said in the message, test and reference; verifying before the build is not possible, LuaRocks builds while it downloads). Next: S7 (`..` and absolute paths in `rock_manifest`), S9 (`hecate package`: RELEASE on tar failure, symlink, denylist on every packed directory), S17 (`%` on Windows), S8 (reproduce exponential `contract diff`), then tick the item.

- 2026-12-13 (fourteenth session): coherence row C12 (`cli-and-packaging.md` against `hecate --help`: 10 documented commands not implemented and unscheduled; spec now lists implemented vs not, new Phase 5 roadmap item `cli` remaining commands). Next: `documentation.md` against `doc` code, then ADRs against the code (check-3 ends), then check 4 and the open gaps (E2).

- 2026-12-13 (thirteenth session): coherence row C11 (networking, logging, testing against net, log, test code; no change needed). Next: cli-and-packaging, documentation, then ADRs.

- 2026-12-13 (twelfth session): coherence row C10 (schemas-and-contracts, container, configuration against the code; no change needed). Next: networking, logging, testing, cli-and-packaging, documentation, then ADRs.

- 2026-12-13 (eleventh session): coherence row C9 (`http-and-routing.md` against http, router, kernel code; no change needed). Next: the remaining specifications listed under row C9.

- 2026-12-12 (tenth session, 2): French pages slice (C8): `check-translations --missing` had an off-by-one (listed 65 pages as untranslated, none is: 62 fr / 61 en user pages, 4/4 maintainer pages); fixed in `tools/tasks/check_translations.lua`. `tools` tests: 566 pass, 3 fail in `cli_e2e_test` (same without the change: doc native/serve in this container, CI is the judge). Idea, not done: a fixture test of `--missing`. Remaining in check 3: ADRs and specs against the code.

- 2026-12-12 (tenth session): CI of 6c3de3b failed only on `gen-catalogue --check` (`packages/README.md` stale after the reactor tagline of C7); catalogue regenerated, typecheck, check-rockspecs, check-links ok. Lesson: after a README tagline change run `gen-catalogue` too.

- 2026-12-11 (ninth session): coherence rows C6 (`llms.txt` dead website links fixed), C7 (reactor README tagline, rockspecs regenerated; the drift noted by the eighth session is closed); typecheck, check-links, check-rockspecs ok. Idea, not done: make `check-links` cover `llms.txt` (why C6 was missed).

- 2026-12-11 (eighth session): roadmap item "hecate-doc ships its theme assets" done (a213e5a, 1c97da4, 2d417ff, 74bf065; `install.lua` keys with `_` for dots, no rename of mermaid.min.js; tools 569 and doc 523 tests, typecheck, check-rockspecs ok). Not verified: `pack-rock` against real LuaRocks (needs Rust build; CI). Known drift: `gen-rockspecs` rewrites openapi, reactor, test rockspecs (README summaries/module order); committing it makes `check-rockspecs` fail on hecate-reactor (README summary 276 chars, limit 255): fix the README first (next run).
- 2026-12-10 (second session): five check-1 steps pushed (509320f, 371f6e9, 7a661ee, 79f2579, 52fab44); each ran the package tests (openapi 85, test 289, unicode 51, doc 523, kernel 454: all green).
- Claimed the gate after the merge of #294 (the last open Phase 3 item, publication of the rocks, is ticked).

- Check 2 (partial, 2026-12-09, Linux): 22 static and gen gates pass (`check-links` only flagged the HANDOFF anchor, fixed); `typecheck` ok;
  native builds net, json, doc, http ok; `lua tools/run.lua test`: 3866 tests, 3862 passed, 4 errored (all `digest` rock: github.com
  archive download blocked by the cloud allowlist, domain needed: `github.com` for `luarocks install digest`; CI installs it).
- Defect found and fixed: nightly `coverage` job lacked the `digest` rock (failed 2026-12-09, 4 errored) (commit `fix(ci)`).
- Latest `main` CI (4f06566) was still in progress at the check; re-read it.

- macOS sanitizer item (2026-12-10): cause found in the CI log: ASan strips `DYLD_INSERT_LIBRARIES` from its own environment (`strip_env=1`), so
  the workers spawned by `hecate test` start without the runtime. Fix: `strip_env=0` in `tools/lib/sanitize.lua`, with a unit test. Confirmed: the macOS `sanitize` job is green on 88d4ff2; roadmap item ticked. (`cli_e2e_test` fails 3 locally in the cloud session; not related, check CI.)

- 2026-12-10 (third session): cli and generate rows added (cli tests: 282 passed, 4 digest errors). Fresh container needs `eval "$(luarocks path)"` and `lua tools/run.lua build-native json net http doc` before `test`.

- 2026-12-10 (fifth session): check-1 rows complete (repository tests, sandbox, native helper).

- 2026-12-11 (seventh session): coherence row C5 (package README statuses ok). Release `0.1.0rc5` tag pushed; `release.yml` queued: when its draft is published by the owner, redo gap E2.
- 2026-12-11 (sixth session): coherence rows C3, C4 (`automation.md` against `--list`; `cli-e2e` and `gen-meta` status cells fixed); typecheck ok.

## Next steps

0. Check 3 (coherence) started 2026-12-11: root `README.md` and `CLAUDE.md` status statements fixed; continue (C1-C7 done) with the rows listed in `docs/reviews/phase-3.md` section 3 (ADRs and specs against code, `llms.txt`, French pages; `automation.md` done, C3/C4).

1. Check 1, completeness: DONE (all ticked items have a row in `docs/reviews/phase-3.md` section 1).
2. Check 2 (third session, 2026-12-10 evening, rows in `docs/reviews/phase-3.md` section 2): DONE on Linux: examples (9, all green), benchmarks (`json/codec`, `plaintext`; no earlier `json/codec` baseline, deferred to the Phase 4 benchmarks item), full test run (3867, 4 errored = `digest` rock, github.com blocked here), `validate-openapi` ok, CI of `main` green on three platforms. **OPEN GAP E2 (blocks the tick):** published `0.1.0rc4` has no binary rock of `hecate-http`, so `hecate serve` of a new project fails; needs a release with that rock (`0.1.0rc5`, the owner tags), then repeat `hecate new` / `hecate install` / `hecate serve` on Linux, macOS and Windows. Not done: a clean-machine run on macOS and Windows, and `hecate` CLI sub-commands beyond `new`/`install`/`serve` (`doc build`, `contract`, `generate *`, `package`, `test`) end to end.
3. Owner asked (2026-12-09) to address the GitHub "Security" and "Quality" items in this gate: the session cannot read code scanning,
   Dependabot or secret scanning alerts (403); ask the owner to paste them, then triage each (fix or defer).
4. Check 3, coherence (not started: ADRs and specs against the code, READMEs, glossary, roadmap, `llms.txt`, `README.md`, `CLAUDE.md`, `automation.md`, French pages; the terminology review already covered vocabulary); check 4: first slice done, finish the audit of `cli` error messages that quote untrusted text and a canary through `hecate serve`; check 5: section 5 of the report is written (OQ-18, OQ-45, OQ-66, OQ-74, OQ-71/72, OQ-84, OQ-34) with recommendations: the `needs-decision` issue is #302 (written 2026-12-10); wait for the owner. Reviewer wave (terminology, API, security, tests) done 2026-12-10, dispositions in the report section 6; five unticked roadmap items added before the gate (terminology pass, API consistency, supply chain of the release, install and package hardening, test gaps): the gate stays unticked until each is done or the owner defers it. Known: `build (macos-latest)` of the release dry-run was never given a runner (twice, infrastructure); owner tags `0.1.0rc5` and then the exit criterion is run on three platforms.
5. Write `docs/reviews/phase-3.md`, triage minors, open or update the `needs-decision` issue, tick the gate only if no gap is open.

## Decisions taken (and where they are recorded)

- Plan revised 2026-12-10 after the owner questioned the estimate (4-6 runs was too light; realistic 8-12). One run per check, evidence written row by row into `docs/reviews/phase-3.md` as work proceeds (create the file in the first run, so an interruption loses nothing): (1) check 1, the ticked items of Phase 3 with command/result/file; (2) check 2 on a clean checkout, CI of `main` on three platforms, benchmarks, CLI end to end; (3) reviewer agents (`/review-package`) over the Phase 3 packages, two or three packages per run; (4) check 3 coherence, English and French; (5) check 4 safe content with the canary test; (6) check 5, triage of every minor with its disposition, `needs-decision` issue for OQ-18 and OQ-45; (7) final clean pass on three platforms, then tick. Do not tick before every row has a disposition.
- Digest pinning of Docker base images: part of THIS pull request (owner go-ahead 2026-12-10, and owner correction: not a separate pull request; #301 closed). Check on the first CI run that the images build (no Docker daemon in the cloud session) and that Dependabot reads `Dockerfile.alpine`/`Dockerfile.debian`.

## Doubts and questions for the owner

- ClusterFuzzLite: DONE and verified by CI (ADR 0034 Accepted by the owner 2026-12-10, no storage repository: the corpus is a workflow artifact). Open: the C fuzz targets of `json` and `http` (unticked roadmap item before the gate). Owner confirmations 2026-12-10: SECURITY.md timelines (7/14/90 days) OK; ruleset on `main` with admin bypass for pull requests done; CII badge skipped (the framework is written by AI). Scorecard alerts: the owner pasted them in several messages (maintained, code-review, token-permissions, vulnerabilities, branch protection, pinned dependencies, fuzzing, SAST, security policy, CII); all triaged in this pull request or recorded above; ask the owner only for any further alert.

- Scorecard findings (owner pasted 7 of 23 so far): fixed serde_json/serde locks, claude.yml permissions, SECURITY.md (timelines 7/14/90 days are a proposal: owner to confirm). Owner actions: branch ruleset on main (Tier 1-3), CII badge, SAST on all commits, fuzzing (OSS-Fuzz or ClusterFuzzLite: needs an ADR for a new third-party action).
- Docker base images pinned by tag, not digest (Scorecard Pinned-Dependencies, 11 findings in docker/*, tools/tests/dockerfile_test.lua fixture, examples with `<version>` placeholders cannot be pinned): proposal to pin by manifest-list digest with Dependabot docker updates; `check-docker` accepts digests already. Needs owner decision, then defer to a roadmap item or OQ.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```

## Owner decisions of 2026-12-10 (chat)

- OQ-18: follow the recommendation (spike first in Phase 4, decide on its report). OQ-45: follow the recommendation (resolved, `docs/open-questions.md`). OQ-66, OQ-74, OQ-71/72, OQ-84, OQ-34: the owner asked for information first; it was given in chat; wait for the answers. New defect found while answering OQ-34: the `hecate-doc` rock ships no theme asset (roadmap item before the gate).

## Owner instruction of 2026-12-13 (chat)

- **The follow-up items before the gate belong to Phase 3 and are done on this branch, not deferred**: terminology pass of the website, API consistency of the commands, supply chain of the release, install and package hardening, test gaps, the C fuzz targets, and the public dependency page (new). The gate is ticked when they are done (or the owner moves one out explicitly). Order proposed: install and package hardening, supply chain, API consistency, test gaps, C fuzz targets, dependency page, terminology pass (largest, last).
- The `rc5` fix for the binary rocks is in its own pull request (#309, only `publish.yml`, the two task printouts, changelog and OQ-167); the owner merges it and tags `rc6`; this branch then repeats the exit criterion on three platforms with `rc6`.
- OQ-167 resolved (keep Windows ARM64 unpublished, ask LuaRocks); OQ-169: no answer needed; OQ-71 `max_content` stays at 10 MiB unless the owner says to drop it; OQ-34 and OQ-168: information given, waiting.
