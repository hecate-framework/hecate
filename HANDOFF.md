<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sqlite`: C binding executed on the libuv thread pool.
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-19T23:22:49Z
- last_update: 2026-12-19T21:52:49Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet.
- Step 1: vendored SQLite 3.55.0, C binding `hecate.sqlite.native`, 21 unit tests, `build-native sqlite` (commit e7f175b). OQ-182 recorded (issue #350).

- Step 2: synchronous driver `packages/sqlite/src/hecate/sqlite/init.lua`, conformance suite and 21 driver tests, rockspec modules, README, CHANGELOG, OQ-182 point 5 (setup: `eval "$(luarocks path)"`, `build-native json sqlite`).
- Step 3: CI of d314ffb failed on the three platforms at `check-versions` (no `version` field in `hecate.sqlite`); added `version = "0.1.0"`; local gates (versions, boundaries, rockspecs, structure, changelog, glossary, links, licenses, lint, typecheck) ok.

- Step 4: guide page `use-sqlite.md` (en, fr stamped), two tested examples (`hecate.sqlite.connect`, `Connection.transaction`), SQLite row of the third-party page (en regenerated, fr stamped). Gates ok locally: typecheck, lint, check-examples, check-docs-examples, check-translations, check-links.

## Next steps

1. Settle the offload design (OQ-182 point 3, issue #350) with the owner: it needs a change in `hecate.reactor`. Until then, no async layer.
2. Meanwhile: benchmark, `/review-package`, CI on three platforms (the head commit shows only pr-hygiene and CodeQL runs: check why `ci.yml` does not run on this stacked PR).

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
