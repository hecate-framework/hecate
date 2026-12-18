<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `postgresql`: protocol v3, SCRAM-SHA-256 (PBKDF2 written in Lua over the HMAC-SHA-256 of `luasodium`, measured at 4096 iterations; `md5` login unsupported: OQ-45, resolved), TLS, prepared statements, COPY, LISTEN/NOTIFY.
- status: in-progress
- lock_until: 2026-12-18T20:11:41Z
- last_update: 2026-12-18T18:41:41Z

## Done

- Claimed. Branch stacked on `claude/relay-sql` (PR #331, itself stacked on #324): `hecate.sql` is not merged yet, merge #324 then #331 first.

## Next steps

1. Read data-access.md, ADR 0014, packages/sql interfaces; plan the steps.
2. Message codec (frontend/backend framing), tests first.
3. Startup, SCRAM-SHA-256, TLS.
4. Simple and extended query protocol, type codecs.
5. COPY, LISTEN/NOTIFY, cancellation.
6. Docs, README, CHANGELOG, roadmap tick.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
