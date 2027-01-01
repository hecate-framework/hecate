---
description: Talk to Redis, Valkey or KeyDB with hecate.redis - connect from a URL, run commands, send a pipeline in one write, run a transaction with MULTI and EXEC, subscribe to channels, and know what happens to the connection when a call is cancelled.
order: 10
---

# Use Redis

*The bookshelf wants a cache and a way to tell other processes that a book changed. How do I talk to Redis, and what must I not do on one connection?*

`hecate.redis` is a client for Redis and the servers that speak its protocol (Valkey, KeyDB). It is written in Lua on top of
`hecate.net`, so it needs no native build, and every call *suspends* the running coroutine while it waits on the network.
It speaks RESP3 and falls back to RESP2 when the server does not know `HELLO 3`. It is a client, not a mapper: you send
commands and read replies.

## Connect and run a command

`redis.connect` takes a URL (`redis://[user[:password]@]host[:port][/database]`, `rediss://` for TLS) or a table of
options (`host`, `port`, `username`, `password`, `database`, `tls`, `protocol`, `client_name`). It logs in and selects
the database before it returns. There is no timeout option: bound the call with `reactor.deadline`, and a login that does not finish closes the connection. A null reply is `nil`.

<!-- example: packages/redis/examples/hecate.redis.connect.lua -->
```lua
-- Connect, set a value and read it back. `HECATE_REDIS_URL` names the server
-- (default redis://127.0.0.1:6379); a null reply is nil.
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  connection:command("SET", "example:greeting", "hello", "EX", 60)
  print(connection:command("GET", "example:greeting"))
  -- Prints: hello
  print(connection:command("GET", "example:absent"))
  -- Prints: nil
  connection:command("DEL", "example:greeting")
end)
```

A reply maps to Lua like this: strings and integers as themselves, doubles as floats, booleans as booleans, arrays and
sets as lists, maps as tables, big numbers as strings. A null inside a list cannot be `nil`, so it is `redis.null`. An
error of the server (`WRONGTYPE`, `NOAUTH`, ...) is raised as `redis.RedisError`, and `err.context.kind` is its first word.
The message is the text of the server (without control characters, cut at 512 bytes) and may repeat arguments of your command, so log `err.context.kind` and
`err.context.command`, not the message.

## Send a pipeline

A pipeline writes all its commands at once and reads all the replies afterwards: one round trip instead of one per
command. The replies come in the order of the commands. A command that fails does not stop the others: its reply is a
`RedisError` value at its position.

<!-- example: packages/redis/examples/hecate.redis.Connection.pipeline.lua -->
```lua
-- A pipeline: one write, one reply per command, in order. A failing command
-- is a RedisError value at its position; the others ran.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  local replies = connection:pipeline(function(pipeline)
    pipeline:command("SET", "example:counter", 10)
    pipeline:command("INCR", "example:counter")
    pipeline:command("LPUSH", "example:counter", "x") -- the key holds a string
    pipeline:command("GET", "example:counter")
  end)
  print(#replies, replies[1], replies[2], replies[4])
  -- Prints: 4	OK	11	11
  print(core.is_instance_of(replies[3], redis.RedisError), replies[3].context.kind)
  -- Prints: true	WRONGTYPE
  connection:command("DEL", "example:counter")
end)
```

## Run a transaction

`connection:transaction` sends `MULTI`, your commands and `EXEC` in one write and returns the replies of `EXEC`. Redis does
not roll back a command that fails while it runs; it is a value in the list. A command refused at queuing time (an unknown
command) makes `EXEC` raise a `RedisError` of kind `EXECABORT`. For optimistic locking send `WATCH` with `command` on a
connection no other computation uses, then `transaction`: if a watched key changed, `TransactionAbortedError` is raised.

<!-- example: packages/redis/examples/hecate.redis.Connection.transaction.lua -->
```lua
-- A transaction: MULTI, the commands and EXEC in one write. With WATCH on a
-- connection of its own, a key changed by someone else aborts the transaction.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local connection <close> = redis.connect(url)
  local other <close> = redis.connect(url)
  connection:command("SET", "example:balance", 100)
  local replies = connection:transaction(function(transaction)
    transaction:command("DECRBY", "example:balance", 30)
    transaction:command("INCRBY", "example:other", 30)
  end)
  print(replies[1], replies[2])
  -- Prints: 70	30

  connection:command("WATCH", "example:balance")
  other:command("SET", "example:balance", 0) -- someone else writes
  local ok, err = pcall(connection.transaction, connection, function(transaction)
    transaction:command("DECRBY", "example:balance", 10)
  end)
  print(ok, core.is_instance_of(err, redis.TransactionAbortedError))
  -- Prints: false	true
  connection:command("DEL", "example:balance", "example:other")
end)
```

## Publish and subscribe

`connection:subscribe(channels, patterns)` puts the connection in subscription mode and returns a `Subscription` that owns
it: open another connection to publish or to run commands. `subscription:next()` waits for the next message and returns
`{ kind, channel, payload, pattern? }`, or nil when the subscription is closed. `subscription:messages()` iterates them.
`subscribe`, `psubscribe`, `unsubscribe` and `punsubscribe` change the subscriptions while another computation waits in `next`.
Computations that wait in `next` at the same time receive one message each.

<!-- example: packages/redis/examples/hecate.redis.Connection.subscribe.lua -->
```lua
-- Publish and subscribe: a subscription owns its connection, so the
-- publisher uses another one.
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")

reactor.run(function()
  local url = os.getenv("HECATE_REDIS_URL") or "redis://127.0.0.1:6379"
  local publisher <close> = redis.connect(url)
  local subscription <close> = redis.connect(url):subscribe({ "example:news" }, { "example:log.*" })
  local received = reactor.fork(function()
    return { subscription:next(), subscription:next() }
  end)
  -- PUBLISH returns the number of receivers: retry until registered
  while publisher:command("PUBLISH", "example:news", "hello") == 0 do reactor.sleep(0.01) end
  while publisher:command("PUBLISH", "example:log.error", "boom") == 0 do reactor.sleep(0.01) end
  local first, second = table.unpack(reactor.join(received))
  print(first.kind, first.channel, first.payload)
  -- Prints: message	example:news	hello
  print(second.kind, second.pattern, second.channel, second.payload)
  -- Prints: pmessage	example:log.*	example:log.error	boom
end)
```

## Cancellation and sharing a connection

Computations may share one connection: each exchange holds it until its replies are read, so replies always match their
requests. If an exchange is cancelled (a deadline) or fails on the transport, the connection **is closed**, because the
stream can no longer be matched to requests; later calls raise `StateError`. Give a slow command such as `BLPOP` a
connection of its own. Waiting in `subscription:next()` is the exception: cancelling the wait loses nothing and the
subscription stays usable.

Replies are bounded (`limits`: `depth`, `elements`, `string_bytes`) so that a misbehaving server cannot
make the client allocate without limit. RESP3 push messages that arrive between replies are given to the `on_push` option.

Lua scripts, a connection pool, cluster and sentinel are not part of this version.
