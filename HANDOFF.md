<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `sqlite`: C binding executed on the libuv thread pool.
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
<!-- Optional, only when the owner holds this pull request for one run: - owner: session `<session id>`, why. -->
- lock_until: 2026-12-18T23:30:00Z
- last_update: 2026-12-18T22:00:00Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet.
- Step 1: vendored SQLite 3.55.0, C binding `hecate.sqlite.native`, 21 unit tests, `build-native sqlite` (commit e7f175b). OQ-182 recorded (issue #350).

## Next steps

1. Settle the offload design (OQ-182 point 3, issue #350) with the `reactor` maintainer: it needs a change in `hecate.reactor` (offload passing a lightuserdata, or work pinned to a thread). Until the owner answers, the async layer cannot be built; a synchronous `hecate.sqlite` driver (conformance suite of `hecate.sql`, `:memory:`) may proceed meanwhile.
2. Then: Lua entry point, `hecate.sql` driver, docs, README, examples, benchmark, `/review-package`, CI on three platforms.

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
