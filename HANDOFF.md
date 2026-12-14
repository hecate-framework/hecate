<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `net`, `http`: the option `check_address(ip)` against requests to internal addresses (OQ-74)
- status: in-progress            <!-- in-progress | waiting-ci | waiting-owner -->
- lock_until: 2026-12-14T23:21:53Z
- last_update: 2026-12-14T21:51:53Z

## Done

- `net.connect` / `net.connect_tls` `check_address` (tests `packages/net/tests/unit/check_address_test.lua`), `http.Client` option (tests `packages/http/tests/integration/client_check_address_test.lua`), READMEs, EN/FR client guide section, changelog. Typecheck, lint, net and http tests pass locally.
- Claimed. PR #320 (first Phase 4 item) holds a lock until 2026-12-14T23:02:30Z, so this run took the second item.

## Next steps

1. Reviewers (security, api) on the diff; apply findings.
2. Wait for CI on the three platforms; fix failures.
3. When green: tick the roadmap item, delete HANDOFF.md, mark PR ready, ask owner review.

## Decisions taken (and where they are recorded)

- Shape fixed by the owner in OQ-74 (Go `Dialer.Control` style callback). A refusal is a `TransportError` with `context.reason == "check_address"`; an error raised by the callback propagates (fail closed). `listen` has no such option.

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals   # once per session: pinned LuaLS into spikes/luals
lua tools/run.lua typecheck     # required before every push (CI fails on any warning)
```
