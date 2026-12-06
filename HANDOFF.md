<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `hecate generate workflow` (ci, contract, docs-pages done; release to do) and its templates; regenerate the monorepo website.yml with it (docs/roadmap.md, Phase 3)
- status: waiting-ci            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-06T20:15:00Z
- last_update: 2026-12-06T18:45:00Z

## Done

- Claimed the item (branch and draft pull request 267).
- `release` kind: tests first, template, command, docs (architecture, reference cli.md, README), CHANGELOG, OQ-158 (issue 268). Typecheck, lint and check-workflows pass locally. Local note: `test cli` shows 5 environment failures (digest rock, json native not built), not related.

- Fixed markdownlint MD056: OQ-158 row lacked its Blocks cell.

- Security review of `release`: no must-fix; fixed stale headers. Open minors (tag glob `**`, no tag/version check, no attestation, no concurrency group) recorded below.

- Owner told this run to take over the pull request (another run owns 269). CI had not run on the last two commits because the branch conflicted with main (`mergeable_state: dirty`, pr-hygiene `startup_failure`); merged main (CHANGELOG conflict, both entries kept). Typecheck ok.

- Security minors settled: tag trigger narrowed to `v[0-9]*` and `[0-9]*` (test first); provenance and concurrency gaps noted in OQ-158.

- `website.yml` assessed: not replaceable (bootstrap, wasm, generation tasks); reason recorded in the roadmap, item ticked.

## Next steps

1. Wait for CI on the three platforms (also validates `check-workflows` on the generated file).
2. When CI is green on the three platforms for the last commit: delete HANDOFF.md, mark ready for review, ask for the owner's review.

## Decisions taken (and where they are recorded)

- `release` = archives plus draft GitHub Release only; rock publication deferred (OQ-158).

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
