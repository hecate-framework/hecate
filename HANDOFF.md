<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `redis`: RESP3, pipelining, publish/subscribe, transactions.
- status: in-progress
- lock_until: 2026-12-15T08:45:34Z
- last_update: 2026-12-15T07:15:34Z

## Done

- Step 5: README, guide page `use-redis` (EN, FR), CHANGELOG, roadmap ticked, 4 tested examples (need HECATE_REDIS_URL).

- Step 1: RESP2/RESP3 codec `hecate.redis.resp` and `hecate.redis.errors`, 13 unit tests, typecheck ok.
- Steps 2 to 4: `redis.connect` (URL or options, HELLO 3 with RESP2 fallback, AUTH/ACL, SELECT, TLS), `command`, `pipeline`, `transaction`, `subscribe` (RESP3 pushes and RESP2), integration tests against a real redis-server (31 tests green, typecheck, lint, boundaries, rockspecs ok).

## Next steps

1. Wait for CI on the three platforms (the redis tests start `redis-server` when on PATH, else print SKIP; check what the CI images have).
2. Reviews done (security, API/terminology); applied: command deny list, nil arguments, bounded replies (total budget), login errors redacted, cleartext password refused, send lock. Not applied (deferred, record in README if kept): `on_push` runs under the connection lock; `redis.connect(url, overrides)` shape and `call`/`command` duplication (API review 2, 5); response-time shield of command replies is not used (a per-command deadline closes the connection, documented).
3. When CI is green and reviews are applied: delete HANDOFF.md, mark ready for review, ask for review in a comment.

## Decisions taken (and where they are recorded)

- Null: `nil` at top level, `redis.null` inside aggregates (a Lua table cannot hold nil). Server errors are `RedisError` (a `DatabaseError`), raised by `command`, values inside a pipeline result.
- A cancelled or failed exchange closes the connection (replies could no longer be matched). `Subscription:next` is the exception: a cancelled wait loses nothing.
- `WATCH` is used with `command` on a dedicated connection, then `transaction`. A subscription owns its connection.

## Doubts and questions for the owner

## Commands to re-run

```sh
eval "$(luarocks path)"   # luv is found only after this
lua tools/run.lua build-native json; lua tools/run.lua build-native net   # once
lua tools/run.lua setup-luals
lua tools/run.lua typecheck
lua tools/run.lua test redis
```
