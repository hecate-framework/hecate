<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mysql`: MySQL and MariaDB protocol, `caching_sha2_password`, TLS (`mysql_native_password` unsupported: OQ-45, resolved).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-20T19:17:28Z
- last_update: 2026-12-20T17:47:28Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet. Merged `origin/main`.

## Next steps

1. Step 1: packet codec, handshake, `caching_sha2_password`, TLS negotiation, scripted-server unit tests (model on the postgresql driver of PR #347).
2. Text protocol, prepared statements (binary protocol), type codecs, conformance suite.
3. MariaDB detection through the descriptor, README, guide page, examples, CHANGELOG, roadmap tick.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
