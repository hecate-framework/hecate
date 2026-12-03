---
description: Bound a slow call with reactor.deadline, share one deadline between several steps, understand what cancellation does to a computation, know what each cancelled read, write, connect and accept leaves behind, and run cleanup that must wait with reactor.shield.
order: 3
---

# Deadlines and cancellation

*A call is too slow. How do I stop waiting for it, and what does stopping leave behind?*

Every service you call can be slow, or silent. A request that waits for ever holds a connection, a coroutine and
memory, and the client has gone anyway. So you give each call a limit, and when the limit passes you stop. This page
shows how to set a limit on the bookshelf's lookups and sockets, what happens to the computation you stop, and what
state a stream is in afterwards. That last part is the one that surprises people: a read that is stopped loses
nothing, but a write that is stopped closes the stream.

The code is the project `examples/bookshelf-concurrent`, which continues the [previous page](concurrency.md). Its
scripts run on a virtual clock, where time jumps to the next timer, so the durations they print are exact.

> [!NOTE] See more: what cancellation is
> [Cancellation](../../reference/glossary.md#concurrency) is a cooperative request to stop a
> [computation](../../reference/glossary.md#concurrency). It is delivered at the computation's next
> [suspension point](../../reference/glossary.md#concurrency), the next call that waits, as an error that unwinds it.
> [The concurrency model](concurrency-model.md#6-cancellation-is-a-request) explains why it is a request and not an
> interruption.

```mermaid
flowchart TD
    D["The deadline passes<br/>(or a scope is cancelled)"] --> W["The computation is<br/>at a call that waits"]
    W --> E["The call raises<br/>DeadlineExceededError"]
    E --> C["Cleanup runs:<br/>close variables close"]
    C --> R["The error reaches<br/>the code that set the limit"]
```

## 1. Bound a call with `reactor.deadline`

`reactor.deadline(limit, fn, ...)` runs `fn(...)` and returns its results. If `fn` is not done when the limit passes,
it cancels `fn` and raises `DeadlineExceededError`. The `limit` is a [timeout](../../reference/glossary.md#concurrency),
a number of seconds, or an instant made by `reactor.at(seconds)`, which is an absolute
[deadline](../../reference/glossary.md#concurrency).

<!-- example: examples/bookshelf-concurrent/tour/deadline.lua -->
```lua
-- Bound the time of a lookup, and share one deadline between two steps. Run
-- it from the project directory: `hecate run tour/deadline.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")
local sources = require("shelfwork.sources")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbn = "9780441172719"
  local started = reactor.now()

  -- In time: the lookup needs 0.03 s and has 0.05 s.
  local record = reactor.deadline(0.05, records.fetch, isbn)
  print(record.title, ("%.2f s"):format(reactor.now() - started))
  -- Prints: Dune	0.03 s

  -- Late: a mirror that takes 5 s. The deadline cancels the lookup, and with
  -- it every source it asked, and raises an error.
  local mirror = { name = "mirror", delay = 5, data = {} }
  started = reactor.now()
  local ok, err = pcall(reactor.deadline, 0.05, records.fetch, isbn, { sources.library, mirror })
  print(ok, core.name(err), ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	DeadlineExceededError	0.05 s

  -- Two steps with a timeout each: each one is in time, the pair is not.
  started = reactor.now()
  reactor.deadline(0.05, sources.fetch, sources.library, isbn)
  reactor.deadline(0.05, sources.fetch, sources.library, isbn)
  print(("two timeouts: %.2f s"):format(reactor.now() - started))
  -- Prints: two timeouts: 0.06 s

  -- Two steps that share one instant: the second gets what is left of it.
  started = reactor.now()
  local finish = reactor.at(started + 0.05)
  reactor.deadline(finish, sources.fetch, sources.library, isbn)
  ok, err = pcall(reactor.deadline, finish, sources.fetch, sources.library, isbn)
  print(ok, core.name(err), ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	DeadlineExceededError	0.05 s
end)
```

Read the prints in order:

- **In time.** The lookup needs 0.03 s and had 0.05 s, so you get the record and the call took what it took.
- **Late.** One of the sources is a mirror that takes 5 s. The deadline passed after 0.05 s. The call did not wait 5 s:
  it raised `DeadlineExceededError` at 0.05 s. And the cancellation went down: the lookup was a scope, so the
  library lookup and the mirror lookup were both cancelled. Nothing keeps running behind the error.
- **Two timeouts.** Each step had 0.05 s, each took 0.03 s, so no step was late. But the pair took 0.06 s. If the
  client was promised an answer in 0.05 s, that is a failure that no single timeout can see.
- **One instant.** The fix is to take one instant, `reactor.at(started + 0.05)`, and pass it to every step. The
  second step receives only what is left of the 0.05 s, and it is cancelled when the instant is reached. This is
  the idiom for a request that has a total budget: compute the instant once, pass it down.

A limit of zero or less, or an instant in the past, expires at once: the call is cancelled at its first suspension
point. A number that is not finite raises `ArgumentError`.

Two classes of error exist, both under `Error`. `DeadlineExceededError` says that a deadline passed. `CancellationError`
says that something else cancelled the computation, an enclosing scope for instance. One is not a kind of the other.
What a stream is left in after them is the same.

A deadline is delivered at suspension points. A loop that calculates and never waits is not interrupted by it: move
that work to the thread pool with [`reactor.offload`](offload-cpu-bound-work.md).

## 2. What a cancelled operation leaves behind

A deadline around a call to `reactor.sleep` leaves nothing. A deadline around a socket leaves a socket, and its state
depends on what the operation had already done. The rule is one sentence: an operation that can be withdrawn leaves its
object intact, and one that cannot is withdrawn by closing the object.

A read or an accept can be withdrawn, because nothing was taken from the peer yet. A write cannot: once the operating
system has taken some of the bytes, nobody knows how many were sent, so the stream is closed instead of left in an
unknown state. The script plays all three on a *notifier*, a service that tells the bookshelf when a book arrives. It
uses sockets, so it runs on the real clock.

<!-- example: examples/bookshelf-concurrent/tour/cancelled_io.lua -->
```lua
-- What a cancelled read, accept and write leave behind, on a notifier that
-- tells the bookshelf when a book arrives. Run it from the project directory:
-- `hecate run tour/cancelled_io.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- This script uses the real clock: sockets are real.
reactor.run(function()
  local listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local port = listener:local_address().port

  -- An accept that nobody answers is cancelled; the listener is intact and
  -- accepts the connection that comes later.
  local ok, err = pcall(reactor.deadline, 0.05, function() return listener:accept() end)
  print(ok, core.name(err), listener:is_closed())
  -- Prints: false	DeadlineExceededError	false

  local notifier = reactor.fork(function()
    local peer <close> = listener:accept()
    reactor.sleep(0.15) -- the notifier has nothing to say yet
    peer:write("new book: 9780441172719\n")
  end)
  local stream <close> = reactor.connect_tcp("127.0.0.1", port)

  -- A read that is cancelled loses nothing: ask again.
  ok, err = pcall(reactor.deadline, 0.05, function() return stream:read() end)
  print(ok, core.name(err), stream:is_closed())
  -- Prints: false	DeadlineExceededError	false
  print((assert(stream:read()):gsub("\n$", "")))
  -- Prints: new book: 9780441172719

  -- A write cannot be taken back: the system may have sent part of it. A
  -- cancelled write closes the stream. Here the peer never reads, so a
  -- large write waits for room that does not come.
  reactor.join(notifier)
  local deaf_listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local deaf = reactor.fork(function()
    local peer <close> = deaf_listener:accept()
    reactor.sleep(0.5) -- never reads
  end)
  local sender <close> = reactor.connect_tcp("127.0.0.1", deaf_listener:local_address().port)
  ok, err = pcall(reactor.deadline, 0.05, function() sender:write(("x"):rep(64 * 1024 * 1024)) end)
  print(ok, core.name(err), sender:is_closed())
  -- Prints: false	DeadlineExceededError	true
  deaf:cancel()
end)
```

Read the three results:

- **The accept.** Nobody connected within 0.05 s, so the accept was cancelled. The listener is open
  (`is_closed()` is `false`) and then accepts the connection that comes later. Any connection already queued is
  kept too. This is how a server stops its accept loop: it cancels the computation that runs it, then closes the listener.
- **The read.** The notifier stayed silent for 0.15 s. The read was cancelled and the stream is still open. Reading
  again got the line. This is the idiom for an idle timeout: read inside a deadline, and on `DeadlineExceededError`
  decide to wait again or close.
- **The write.** The peer never reads, so a 64 MiB write cannot finish. The deadline cancelled it, and the stream is
  closed. Treat a cancelled write as the end of the connection, and open a new one.

The full list, by what each operation withdraws:

- **Intact after a cancellation:** every read (`read`, `read_line`, `read_until`, `read_exact`, `read_some`), the
  accept of a `TcpListener` or `PipeListener`, and `UdpSocket:receive_from`. No byte and no datagram is lost.
- **Closed after a cancellation:** `write`, `shutdown` (unless it had completed), `UdpSocket:send_to`, a TLS
  handshake that outlasts `handshake_timeout`, and a `writer:flush` or a `writer:write` that flushes.
- **A connect** (`net.connect`, `net.connect_pipe`) closes its half-open connection and does not try another address.

The deadline around `net.connect` bounds the name resolution too, because the call resolves the host inside. This
gives the whole connection five seconds, resolution included:

```lua
local stream <close> = reactor.deadline(5, net.connect, "example.org", 80)
```

`net.connect_tls` has two bounds. The deadline you wrap around it bounds the whole call: resolution, TCP connect and
TLS handshake. The option `handshake_timeout` (10 seconds by default) bounds the handshake alone. A name that ends in
`_timeout` is always a duration; a deadline is an instant or a duration given to `reactor.deadline`.

```lua
local stream <close> = reactor.deadline(5, net.connect_tls, host, 443, { handshake_timeout = 5 })
```

### The poisoned writer

A `BufferedWriter` collects small writes and sends them in larger pieces. If its flush fails or is cancelled, it cannot
say how much of its buffer left, and sending the rest would put bytes after a gap. The writer is therefore *poisoned*:
every later call raises a `NetworkError` whose `cause` is the failure that poisoned it. For a cancelled flush the
cause is the `CancellationError` that the write received, even when a deadline cancelled it.

```lua
local ok, err = pcall(reactor.deadline, 2, function() writer:flush() end)
if not ok then
  -- The stream is closed and the writer is poisoned: open a new connection.
end
```

`BufferedWriter:close` flushes the bytes it still holds, under `reactor.shield` (section 3), so that the flush
completes inside a `<close>` block even while the computation is being cancelled. The option `close_timeout` (5 seconds
by default) bounds that flush: if the peer is stuck, `close` raises `DeadlineExceededError`, the writer is closed
anyway and the unsent bytes are dropped. `close` does not shut the stream down; to end a conversation cleanly, call
`shutdown` too ([The transport model](../down-to-the-network/transport-model.md)).

### Other operations

The same rule holds beyond streams. A cancelled `reactor.run_process` terminates its child. A cancelled `process:wait()`
leaves the child running. A cancelled `peer:receive()` keeps the peer and loses nothing; a cancelled `peer:send()`
closes it. A call to `reactor.offload` that is still waiting in the queue never starts; one that is running cannot be
interrupted, and its caller is released at once ([Offload CPU-bound work](offload-cpu-bound-work.md)).

## 3. Run cleanup while a scope is cancelled

Cancellation is an error, so the computation unwinds, and its `<close>` variables close on the way. That is what makes
`local stream <close> = ...` safe: a cancelled computation does not leak the stream.

There is a catch. Once a [scope](../../reference/glossary.md#concurrency) is cancelled, every suspension point inside
it raises again, until the computation ends. A cleanup step that has to wait, such as saving progress to a slow service
or sending a closing message, raises at its first wait and never completes.

`reactor.shield(limit, fn)` runs `fn` out of reach of the cancellation of its enclosing scopes. The `limit` is its own
deadline, required, so that a stuck peer cannot block a shutdown.

<!-- example: examples/bookshelf-concurrent/tour/cleanup.lua -->
```lua
-- What the cleanup of a cancelled computation may do. Run it from the project
-- directory: `hecate run tour/cleanup.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local archive = {}

  -- A cleanup that has to wait: it saves the progress of the import to a
  -- slow service.
  local function save_progress()
    reactor.sleep(0.01)
    archive[#archive + 1] = "progress saved"
  end

  --- An import that is too slow for its deadline, and whose `<close>`
  --- variable runs `cleanup` as the import is cancelled.
  local function import_with(cleanup)
    archive = {}
    local ok, err = pcall(reactor.deadline, 0.02, function()
      local _ <close> = setmetatable({}, { __close = cleanup })
      reactor.sleep(1) -- the import
    end)
    return ok, core.name(err), #archive
  end

  -- Unprotected: the scope is cancelled, so the wait of the cleanup raises
  -- again and the progress is lost.
  print(import_with(save_progress))
  -- Prints: false	DeadlineExceededError	0

  -- In a shield, bounded by a deadline of its own, the cleanup completes.
  -- The error of the deadline is raised all the same.
  print(import_with(function() reactor.shield(1, save_progress) end))
  -- Prints: false	DeadlineExceededError	1
end)
```

The first print is the failure. The import was cancelled by its deadline, the `<close>` variable ran the cleanup, the
cleanup tried to wait 0.01 s, and the wait raised: the progress was not saved (the count is 0). In the second, the
same cleanup runs in a shield of one second and completes (the count is 1). The error of the deadline is raised all
the same: the shield protects the cleanup, not the computation. A cancellation that arrives while the shield runs is
not lost either; it is raised again at the first suspension point after the shield.

Use a shield for the few lines that really have to wait, and keep it short. A body that never suspends is not bounded
by its limit, and nested shields each bound only their own body.

## Going further

- [Offload CPU-bound work](offload-cpu-bound-work.md): a deadline cannot interrupt a loop that never waits. Here is
  where that loop goes.
- [Run processes and pass connections](run-processes-and-pass-connections.md): cancel a child program, and what
  `kill` does that cancellation does not.
- [Concurrency](concurrency.md): the scopes and `select` that decide who is cancelled.
- [Connect and serve over TCP](../down-to-the-network/connect-and-serve-over-tcp.md): the streams of this page, in full.
- [HTTP limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md): the timeouts the server applies to
  requests for you.
- Reference: [`reactor.deadline`](../../reference/reactor/functions/deadline.md),
  [`reactor.shield`](../../reference/reactor/functions/shield.md),
  [`BufferedWriter`](../../reference/net/BufferedWriter.md).
