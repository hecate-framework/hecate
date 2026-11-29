<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: Website: Diátaxis structure, English source, French locale enabled, MDN-like theme, getting-started tutorial, reference generated from annotations, built by `hecate doc` (ADR 0012, after OQ-11)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-11-29T20:15:00Z
- last_update: 2026-11-29T18:45:00Z

## Done

- French reference index brought in step with the English one (commit: see branch log).
- Six `http` pages translated into French (`explanation/http-model`, five how-tos) with the glossary terms; `serve-http` links the English `map-domain-errors-to-problem-details` until that page is translated.
- Five more how-to pages translated (`map-domain-errors-to-problem-details`, `configure-an-application`, `filters`, `use-the-container`, `install-hecate`); `serve-http` now links the French map-domain-errors page.
- French mirror of `explanation/concurrency-model` (commit: see branch log).
- French mirrors of `explanation/object-model`, `normalise-unicode-strings`, `offload-cpu-bound-work`, `concurrency` (commit: see branch log). The anchor `#run-cleanup-while-the-scope-is-cancelled` link is dropped until the French `deadlines-and-cancellation` is retranslated.
- Seven remaining English-only pages translated (3 how-to, 2 reference, 2 maintainer); fr glossary gained the Configuration section; fr indexes link them (commit: see branch log).

- fr glossary synced (assertion, runner, reporter, user/maintainer documentation, guide, API reference rows; commit: see branch log).

- Kernel how-to `build-an-application` + tested example `hecate.Application.feature_modules` (Phase 2 gate P7); typecheck, check-docs-examples, check-links ok (commit: see branch log).

- French mirror of `build-an-application` + fr how-to index entry; check-links, check-glossary, check-docs-examples ok (commit: see branch log).

- English tutorials section: `tutorials/index.md` and `tutorials/your-first-api.md` (verbatim `examples/hello/src/hello/init.lua`); check-docs-examples, check-links, check-glossary ok (commit: see branch log).

- French mirror of the tutorials (`website/user/fr/tutorials/`); check-docs-examples, check-links, check-glossary ok (commit: see branch log).

- Task `check-translations` (+ `tools/lib/translations.lua`, test, automation.md row, CHANGELOG); typecheck, lint ok (commit: see branch log).

## Next steps

1. Run `lua tools/run.lua check-translations`: 23 French pages are stale or carry a `source_revision` that is no longer a commit (squash-merged history). Retranslate each against its current English page (glossary terms), restamp with the HEAD revision of the English edit, until the task is clean. Stale ones: schemas-and-contracts, deliver-to-a-server, encode-and-decode-json, route-requests, test-an-application, validate-with-schemas, reference/cli, maintainer measure-performance; unknown stamp: the rest (index pages, tls/transport/multi-process, tcp, deadlines, log, udp, glossary, project-documentation...). Do not just restamp: that would falsify it.
2. Then wire `check-translations` into the `docs-checks` job of `ci.yml`, tick the item and finish.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
export LUA_CPATH="/opt/lua-5.5/lib/lua/5.5/?.so;;"   # luv for tests in cloud
lua tools/run.lua build-native json
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
