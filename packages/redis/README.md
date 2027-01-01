# `hecate-redis`

> Redis client (RESP3 with RESP2 fallback), compatible with Valkey and KeyDB.

| | |
|---|---|
| Module | `hecate.redis` |
| Rock | `hecate-redis` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha — RESP3 with RESP2 fallback, commands, pipelining, `MULTI`/`EXEC`, publish/subscribe, TLS and ACL login implemented; Lua scripts, connection pool, cluster and sentinel not yet |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`net`](../net) |
| Used by | — |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0014](../../docs/adr/0014-wire-protocol-drivers-in-lua.md) |
| Agent | [`pkg-redis`](../../.claude/agents/pkg-redis.md) |
| Repository | read-only mirror `hecate-framework/hecate-redis`, generated from this directory (ADR 0017) |

## Responsibilities

- commands, pipelining, transactions (`MULTI`/`EXEC`)
- publish/subscribe
- Lua scripts
- connection pool, TLS, ACL authentication
- cluster and sentinel (later)

## Non-goals

- object mapping

## Standards and references

- RESP3 specification

## Public API

Functions marked *suspends* are `---@async`. Every file of `examples/` is tested; they need a
server (`HECATE_REDIS_URL`). The guide: [Use Redis](../../website/user/en/guide/handle-real-traffic/use-redis.md).

| Name | Description |
|---|---|
| `redis.connect(target, overrides?)` | *suspends*. `target` is a URL (`redis://[user[:password]@]host[:port][/db]`, `rediss://` for TLS) or an options table; `overrides` replace its options. The options are `host`, `port`, `username`, `password`, `database`, `tls` (`true` or the options of `net.connect_tls`), `protocol` (2 or 3), `client_name`, `nodelay`, `keepalive`, `on_push`, `limits`. Options are checked first (`ArgumentError`; a `username` needs a `password`). Logs in with `HELLO 3 AUTH` and falls back to RESP2 (`AUTH`) for a server without it. A refused login raises `RedisError` and closes the connection. |
| `redis.parse_url(url)` | The options a URL stands for. |
| `connection:command(name, ...)`, `connection:call(args)` | *suspend*. One command; its reply (`nil` for a null; `redis.null` inside an aggregate). A server error is raised as `RedisError` (`context.kind`, `context.command`). |
| `connection:pipeline(fn)` | *suspends*. `fn(pipeline)` queues commands with `pipeline:command(...)`; one write, all replies in order, errors as `RedisError` values in the list. |
| `connection:transaction(fn)` | *suspends*. `MULTI`, the commands and `EXEC` in one write; the replies of `EXEC`. `EXECABORT` is a `RedisError`; a null `EXEC` (a `WATCH`ed key changed) is a `TransactionAbortedError`. |
| `connection:subscribe(channels?, patterns?)` | *suspends*. Subscription mode (RESP3 pushes or RESP2); returns a `Subscription` that owns the connection. |
| `subscription:next()`, `messages()` | *suspends*. The next message `{ kind, channel, payload, pattern? }` (`kind` is `message` or `pmessage`), nil once closed. Cancelling the wait loses nothing. |
| `subscription:subscribe/psubscribe/unsubscribe/punsubscribe(names)`, `count()`, `close()` | Change the subscriptions (acknowledgements are consumed by `next`), the count last acknowledged, close the connection. |
| `connection:protocol()`, `is_closed()`, `close()` | Protocol in use (2 or 3); `<close>`-able. |
| `redis.RedisError`, `redis.TransactionAbortedError`, `redis.null`, `redis.resp` | Error classes (`RedisError` is a `core.DatabaseError`), the null of aggregates, the codec (`encode`, `decode`). |

Behaviour to know: a password is refused on a plain connection to a host other than the local machine (`tls`, or `allow_cleartext_auth = true`); the text of a refused login is replaced by its kind (it may echo the password); commands that break one-reply-per-request (`SUBSCRIBE`, `MONITOR`, `MULTI`, `CLIENT REPLY`, ...) are refused with `ArgumentError`; the `on_push` callback runs while the connection is held, so it must not use that connection; computations may share a connection (exchanges are serialised, replies always match requests); an exchange that is
cancelled or fails on the transport closes the connection; replies are bounded by `limits` (`depth` 32, `elements` 1 Mi and `string_bytes` 64 MiB; the last two are also budgets for a whole reply).

Safe content: a refused login and a `ProtocolError` do not quote what was sent or received. The message of a `RedisError` from a command is the text of the server (control characters removed, at most 512 bytes), which may repeat arguments of the command (an unknown command does): treat it as never to be logged, and log `context.kind` and `context.command`.

Known limitation: a server that refuses `MULTI` itself (an ACL rule) runs the queued commands one by one before `EXEC` fails.

Benchmark (no server): `lua tools/run.lua bench redis/codec`.

## Not yet

Lua scripts (`EVAL`/`EVALSHA` helper), a connection pool, cluster and sentinel, client-side caching.

## Layout

```text
src/hecate/redis/init.lua        public entry point, `connect`
src/hecate/redis/connection.lua  connection, pipeline, transaction, subscription
src/hecate/redis/resp.lua        RESP2/RESP3 codec
tests/unit/  tests/integration/  (a server: HECATE_REDIS_URL, or redis-server / valkey-server on the PATH)
benchmarks/codec.lua             encoding and decoding, no server
examples/
```
