<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `net`, `http`: the option `check_address(ip)` against requests to internal addresses (OQ-74)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-14T23:11:02Z
- last_update: 2026-12-14T21:41:02Z

## Done

- Claimed. PR #320 (first Phase 4 item) holds a lock until 2026-12-14T23:02:30Z, so this run took the second item.

## Next steps

1. Tests first in `packages/net/tests`: `check_address` in `net.connect` and `net.connect_tls` (refused address dropped, none left = TransportError naming the refusal, literal IP, name with a safe and an unsafe address).
2. Implement in `packages/net/src/hecate/net/tcp.lua` and `tls.lua` (option allowed in CONNECT_OPTIONS / TRANSPORT_KEYS, never passed to the reactor).
3. `hecate.http.Client` option `check_address`, passed to every new connection (redirects included; the pool reuses without a call). Tests first.
4. README (net, http), client guide EN and FR (SSRF), CHANGELOG, typecheck, lint, tests, reviewers (security, api).
5. Wait for CI, tick the roadmap item, delete HANDOFF.md, mark PR ready.

## Decisions taken (and where they are recorded)

- Shape fixed by the owner in OQ-74 (Go `Dialer.Control` style callback).

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
