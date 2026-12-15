<!-- Relay handoff note. Lives only on relay branches; deleted before review. -->
# Handoff

- roadmap_item: `redis`: RESP3, pipelining, publish/subscribe, transactions.
- status: in-progress
- lock_until: 2026-12-15T08:28:00Z
- last_update: 2026-12-15T06:58:00Z

## Done

- Step 1: RESP2/RESP3 codec `hecate.redis.resp` and `hecate.redis.errors`, 13 unit tests, typecheck ok.
- Steps 2 to 4: `redis.connect` (URL or options, HELLO 3 with RESP2 fallback, AUTH/ACL, SELECT, TLS), `command`, `pipeline`, `transaction`, `subscribe` (RESP3 pushes and RESP2), integration tests against a real redis-server (31 tests green, typecheck, lint, boundaries, rockspecs ok).

## Next steps

1. Step 5: package README (status, API), website pages (EN + FR; see how other packages do it), CHANGELOG `[Unreleased]`, tick the roadmap, CI service container for redis (HECATE_REDIS_URL) if the workflows have a place for it, then run the other gates (`check-links`, `check-docs-examples`, `check-changelog`, `check-translations` if any) and `/review-package redis` (security, api, terminology).
2. Lua scripts (EVAL/EVALSHA helper), connection pool, cluster and sentinel are in the README responsibilities but not in this roadmap item: record as deferred in the roadmap/README.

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
