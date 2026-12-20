<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `mysql`: MySQL and MariaDB protocol, `caching_sha2_password`, TLS (`mysql_native_password` unsupported: OQ-45, resolved).
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-20T19:34:05Z
- last_update: 2026-12-20T18:04:05Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet. Merged `origin/main`.

- Step 1: packet codec, handshake, `caching_sha2_password`, TLS, errors, scripted server, 39 tests (commit f568f40). OQ-186 recorded (issue #358; renumbered from 181, which postgresql uses). The sha256 reference-vector test is skipped here (no luasodium): CI must run it.

## Next steps

1. Text protocol, prepared statements (binary protocol), type codecs, conformance suite.
2. MariaDB detection through the descriptor, README, guide page, examples, CHANGELOG, roadmap tick.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

- OQ-186 (#358): RSA for `caching_sha2_password` without TLS.

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
