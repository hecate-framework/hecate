<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `redis`: RESP3, pipelining, publish/subscribe, transactions.
- status: in-progress
- lock_until: 2026-12-15T08:11:20Z
- last_update: 2026-12-15T06:41:20Z

## Done

## Next steps

1. Step 1: RESP2/RESP3 codec (pure, unit-tested), error classes.
2. Step 2: connection (HELLO 3 with RESP2 fallback, AUTH/ACL, commands, typed replies).
3. Step 3: pipelining (replies matched to requests), MULTI/EXEC transactions.
4. Step 4: publish/subscribe with RESP3 push messages (and RESP2 subscribe mode).
5. Step 5: integration tests against redis-server, README, website pages (EN + FR), CHANGELOG, tick the roadmap, rockspec modules.

## Decisions taken (and where they are recorded)

## Doubts and questions for the owner

## Commands to re-run

```sh
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
lua tools/run.lua test redis
```
