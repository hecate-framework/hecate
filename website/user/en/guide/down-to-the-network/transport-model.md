---
description: What a network connection is, how bytes travel between two processes, and why hecate.net suspends a coroutine instead of calling you back - streams, back-pressure, half-close, buffering, cancellation and why close never suspends.
order: 1
---

# The transport model

*What happens between my `write` and the other process's `read`, and why does the API look the way it does?*

Most of Hecate hides the network from you: you declare a route and the framework serves it. This page goes under that
hood. It starts with what a network connection is, in plain words, and ends with the rules `hecate.net` follows when
bytes are slow, late or never come. You need no prior knowledge. Every later page of this part builds on this one.

## 1. What a network connection is

Two programs that want to talk need three things: an **address** that says which machine (`127.0.0.1` is "this very
machine"), a **port** that says which program on it (a number from 1 to 65535), and a rule for what the bytes mean.
The network itself only moves small, independent packets, and it may lose, repeat or reorder them.

**TCP** ([RFC 9293](https://www.rfc-editor.org/rfc/rfc9293)) is the layer that hides this. The operating system keeps,
for each pair of programs, a **connection**: it numbers the bytes, resends the lost ones, reorders what arrived out of
order, and hands the program a clean, ordered flow of bytes. Each end of a connection is a **socket**. A program that
waits for others to call it has a **listening socket**: for each caller that arrives, it **accepts** a new connection.

```mermaid
flowchart TD
    A["your code<br/>read, write, accept"] --> B["hecate.net<br/>streams, buffers, TLS"]
    B --> C["hecate.reactor<br/>suspends and resumes coroutines"]
    C --> D["libuv<br/>asks the system to tell it when ready"]
    D --> E["the operating system<br/>TCP: order, retransmission, windows"]
    E --> F["the network<br/>unordered, lossy packets"]
```

Read the picture from the bottom: each layer gives the one above it a simpler promise. The system turns packets into
an ordered byte flow. `hecate.reactor`, the package that owns the event loop, wraps the handles of libuv once (TCP,
UDP, pipes, name resolution). `hecate.net` builds on it and adds name resolution before connecting, the buffered
reader and writer, and TLS. `net` never talks to libuv itself: everything that waits goes through the
[reactor](../../reference/glossary.md#concurrency), so the rules below hold for every transport.

A connection has a short life that is the same whatever you build on it:

```mermaid
sequenceDiagram
    participant C as client
    participant S as server
    Note over S: listen on a port
    C->>S: connect (three packets, the handshake)
    Note over S: accept returns a connection
    C->>S: bytes
    S->>C: bytes
    C->>S: shutdown (no more bytes from me)
    S->>C: last bytes
    S->>C: close
```

The handshake costs one round trip before the first byte can move. That is why Hecate's HTTP client keeps connections
and reuses them, and why the next page counts the round trips of an exchange.

## 2. A stream is bytes, not messages

TCP gives you a [stream](../../reference/glossary.md#concurrency): an ordered sequence of bytes that is read, written
and closed in order. A file, a Unix socket, a named pipe and a TLS session are streams too, so one API covers them.

The surprise for a newcomer is what a stream does *not* keep: the boundaries of your writes. Write 14 bytes three
times and the other side may read 14, 28, 42 or 5 bytes at once. The importer below writes three ISBNs, one write each;
the worker reads once, after all three arrived:

<!-- example: examples/bookshelf-network/tour/stream_framing.lua -->
```lua
-- A stream keeps the order of the bytes, not the boundaries of the writes.
-- Run it from the project directory: `hecate run tour/stream_framing.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local ready = reactor.Channel()
  local received = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    ready:receive() -- the importer has written everything
    received:send(peer:read(4096)) -- one read
  end)

  local importer <close> = net.connect("127.0.0.1", listener:local_address().port)
  importer:write("9780441172719\n")
  importer:write("9780141439587\n")
  importer:write("9780156001311\n")
  ready:send(true)

  -- Three writes of 14 bytes: one read returns what the system has received.
  local chunk = received:receive()
  print(#chunk, select(2, chunk:gsub("\n", "")))
  -- Prints: 42	3
end)
```

Notice the print: one read returned all 42 bytes, and the three lines are inside it. A program that reads with
`read(4096)` and expects one ISBN will break the day the network chops the stream differently. This is why every
protocol defines its own **framing**: lines ending in a line feed, a length before the data, an empty line after a
head. The reader of `hecate.net` helps with the common cases (`read_line`, `read_until`, `read_exact`), and the next
pages use them.

The `Stream` interface asks for three operations:

- `read(max)` returns the bytes one receive delivered, at most `max` of them. It never returns an empty string. It
  returns `nil` at the end of the stream.
- `write(data)` accepts all of `data`, or raises. It never reports a partial write.
- `close()` is idempotent and never suspends, except `BufferedWriter:close`, which flushes first.

A stream may also offer `shutdown()` for a half-close, and `is_closed()`. Streams are `<close>`-able. They compose: the
buffered reader and writer work over any stream, and a TLS stream is a stream over another stream, which it owns. A UDP
socket is not a stream: each call moves one datagram, and boundaries matter ([UDP, Unix sockets, named pipes and
DNS](udp-pipes-and-dns.md) explains it).

## 3. Why a call suspends instead of calling you back

A call such as `read` has to wait: the answer is not there yet. A program has three classic ways to wait.

- **Block a thread.** Simple to read, but one thread per connection: thousands of idle connections cost thousands of
  threads.
- **Callbacks.** One thread serves everyone, but your code is cut into pieces: "when the bytes arrive, call this
  function". The logic of one conversation is spread over many functions, and an error has no single place to go.
- **Suspension.** Your code is written as if it blocked. The call *suspends* the running
  [coroutine](../../reference/glossary.md#concurrency), Lua's own unit of execution, and the reactor runs the other
  coroutines in the meantime. When the system has an answer, the reactor resumes the coroutine exactly where it
  stopped.

Hecate takes the third way. No callback is ever exposed to your code.

```mermaid
sequenceDiagram
    participant A as coroutine A
    participant R as reactor
    participant B as coroutine B
    participant O as operating system
    A->>R: read (suspend)
    R->>O: tell me when bytes arrive
    R->>B: run B meanwhile
    B->>R: write (suspend)
    O-->>R: bytes for A
    R->>A: resume with the bytes
```

One thread runs everything, yet A reads like sequential code:

```lua
local line = reader:read_line()
writer:write(answer(line))
writer:flush()
```

The price is a rule: such functions must run in a coroutine managed by the reactor, for instance inside `reactor.run`
or a request of the server. Outside one, they raise `NonYieldableContextError`. So do they inside a function that Lua
cannot yield across, such as the comparator of `table.sort`.

> [!NOTE] See more: the whole concurrency model
> This page uses `fork`, `deadline` and `Channel` without teaching them. [The concurrency
> model](../concurrency-and-processes/concurrency-model.md) explains computations, scopes, futures and why a
> suspended call never blocks the reactor.

## 4. Back-pressure: a fast writer meets a slow reader

What if the importer writes faster than the worker reads? Without a rule, the bytes pile up in memory until the
process dies. The rule of Hecate is [back-pressure](../../reference/glossary.md#concurrency): the producer *suspends*
instead of piling data up.

```mermaid
flowchart LR
    W["writer"] --> SB["send buffer<br/>of the system"]
    SB --> RB["receive buffer<br/>of the peer"]
    RB --> R["reader"]
    R -. "reads slowly" .-> RB
    RB -. "full: the window closes" .-> SB
    SB -. "full: write waits" .-> W
```

Follow the dotted arrows. The reader is slow, so its receive buffer fills. TCP tells the sender to stop, with a
**receive window** that shrinks to zero. The sender's own buffer fills. The next `write` has nowhere to put its bytes,
so it *suspends* until there is room. The importer waits, and nothing grows. In the script, the worker does not read
at all, and the importer tries to write 256 MiB under a deadline of 0.3 seconds:

<!-- example: examples/bookshelf-network/tour/backpressure.lua -->
```lua
-- Back-pressure: an importer writes a huge export to a worker that has not
-- started to read, and `write` suspends. Run it from the project directory:
-- `hecate run tour/backpressure.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local release = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    release:receive() -- the worker is busy: it reads nothing yet
    while peer:read() do end
  end)

  local importer = net.connect("127.0.0.1", listener:local_address().port)
  local block = ("x"):rep(65536)
  local sent = 0
  local ok, err = pcall(reactor.deadline, 0.3, function()
    for _ = 1, 4096 do -- 256 MiB, far more than the buffers of the system
      importer:write(block)
      sent = sent + #block
    end
  end)
  print(ok, core.is_instance_of(err, core.DeadlineExceededError))
  -- Prints: false	true
  print(sent > 0, sent < 4096 * #block)
  -- Prints: true	true

  -- A write that was cancelled closes the stream: how much of it left is
  -- unknown.
  print(importer:is_closed())
  -- Prints: true
  release:send(true)
end)
```

Notice three things. The deadline ended the loop, so `write` really did suspend (the first print). Some bytes were
accepted before it stalled, but far fewer than 256 MiB (the second). And the importer is closed (the third), for a
reason the section on cancellation gives. The same rule works on the reading side: a TCP stream reads ahead up to
64 KiB, then stops reading until your code catches up, so the window of the peer closes in turn. A message pipe does
not read ahead.

The buffered reader also bounds what a peer can make you hold: a line or record is limited to 65536 bytes by default,
and `read_exact` takes a `limit` for the same reason. A hostile peer that never sends a line feed cannot grow your
memory without bound.

## 5. Half-close: "I have nothing more to say"

A connection has two directions. How does a client say "that was my whole request" without hanging up, since it still
wants the answer? With `shutdown()`, which ends the outgoing direction and leaves the incoming one open. This is a
[half-close](../../reference/glossary.md#concurrency).

```mermaid
sequenceDiagram
    participant I as importer
    participant W as worker
    I->>W: three ISBNs
    I->>W: shutdown (end of my stream)
    Note over W: read returns nil: the request is complete
    W->>I: imported 3 books
    W->>I: close
```

<!-- example: examples/bookshelf-network/tour/half_close.lua -->
```lua
-- Half-close: an importer sends its ISBNs, says that nothing more follows, and
-- keeps reading to get the receipt. Run it from the project directory:
-- `hecate run tour/half_close.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  reactor.fork(function()
    local peer <close> = listener:accept()
    local reader, writer = peer:reader(), peer:writer()
    local count = 0
    while reader:read_line() do count = count + 1 end -- until the half-close
    writer:write(("imported %d books\n"):format(count))
    writer:flush()
  end)

  local importer <close> = net.connect("127.0.0.1", listener:local_address().port)
  importer:write("9780441172719\n9780141439587\n9780156001311\n")
  importer:shutdown() -- nothing more from this side; the stream stays readable
  print(importer:reader():read_line())
  -- Prints: imported 3 books
end)
```

The worker counts lines until `read_line` returns `nil`, which is the half-close, then answers on the same
connection. Notice that the receipt arrives after `shutdown`: the importer could still read. Protocols that mark the
end of a request this way rely on it. For TLS, `shutdown()` also sends the `close_notify` alert that tells the peer
nothing was cut ([TLS trust and security](tls-trust-and-security.md) explains why that matters).

## 6. Buffering: collect small writes, keep unread bytes

Each `write` on a raw stream is a call to the system. The **buffered writer** collects small writes and sends them when
you call `flush`, or when its buffer reaches its capacity (16384 bytes by default, the size of one TLS record). A
payload at least as large as the capacity, written while nothing is buffered, goes to the stream directly, without a
copy. The **buffered reader** keeps bytes that arrived but were not consumed, so that `read_line` can return one line
and keep the next. `read_until` searches each chunk once, so its cost is linear in the length of the record however it
was chunked.

Neither owns its stream: closing a reader or a writer does not close the stream under it. Closing a writer flushes what
it still holds, even when the surrounding scope is cancelled, bounded by `close_timeout` (five seconds by default).

A writer whose flush failed or was cancelled is *poisoned*: it cannot know how much was sent. Until it is closed,
every later `write` or `flush` raises a `NetworkError` whose `cause` is the original failure. Closing a poisoned
writer closes it without raising, because its failure was reported already.

## 7. Cancellation: what is lost, and what is not

Any operation can be [cancelled](../../reference/glossary.md#concurrency), by a deadline or by its scope. No
operation takes a timeout argument: you wrap it in `reactor.deadline`. What survives depends on a fact about libuv: it
can withdraw a pending read or accept, but it cannot withdraw a write, a connect or a shutdown that was already handed
to the operating system. The rules follow:

- A cancelled `read`, `accept` or `receive_from` leaves the object usable and loses nothing.
- A cancelled `write`, `send_to`, `shutdown` or `connect` closes the object, because how much was sent is unknown.

That is why the importer of section 4 was closed. Here is the first rule at work: a deadline cancels a read on a silent
worker, and the next read gets the late answer.

<!-- example: examples/bookshelf-network/tour/cancel_read.lua -->
```lua
-- Cancellation: a deadline around a read on a silent worker. The read is
-- withdrawn and nothing is lost. Run it from the project directory:
-- `hecate run tour/cancel_read.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local answer = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    answer:receive() -- silent until told to answer
    peer:write("OK Dune\n")
    peer:read() -- until the client closes
  end)

  local client <close> = net.connect("127.0.0.1", listener:local_address().port)
  local reader = client:reader()
  local ok, failure = pcall(reactor.deadline, 0.05, function() return reader:read_line() end)
  print(ok, core.is_instance_of(failure, core.DeadlineExceededError), client:is_closed())
  -- Prints: false	true	false

  -- The stream and the reader are intact: the late answer is read now.
  answer:send(true)
  print(reader:read_line())
  -- Prints: OK Dune
end)
```

Notice that `client:is_closed()` is `false` after the cancellation, and that the answer that came later was not lost.
The table of every operation is in [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md).

## 8. One reader at a time

One coroutine reads, accepts or receives at a time on an object. A second concurrent call raises `core.StateError`
instead of waiting: two readers would split the bytes of one stream between them, and what each sees would depend on
scheduling. Writes behave differently: writes from several coroutines are queued in call order, and a buffered reader
or writer also queues a second concurrent call instead of raising.

Create one buffered reader per stream and keep it. The library does not enforce it: a second reader over the same
stream is not refused, and the two readers split its bytes.

## 9. Why `close` never suspends

`close` is the last thing that runs when a `<close>` block ends, and that includes the end caused by a cancellation. A
cancelled coroutine must release its resources without waiting for the network. So `close` returns at once, and wakes
every coroutine waiting on the object with `ECANCELED`.

The consequence is that the `close` of a stream cannot do work that needs the network: it cannot send a TLS
`close_notify`. You do that explicitly, before the block ends, with `stream:shutdown()`. A buffered writer is the one
exception: its `close` flushes the buffered bytes under `reactor.shield`, so the flush survives a cancellation, and
`close_timeout` keeps a stuck peer from blocking it.

## 10. When it fails

A failure of the transport raises `reactor.TransportError`, a `NetworkError`. `context.errno` is the libuv name, such as
`ECONNREFUSED` (nobody listens), `EPIPE` (the peer is gone) or `EBADF` (the object is closed), and `context.operation`
names the operation. `IoError` is kept for the file system and processes. A failed TLS handshake or verification raises
`TlsError`, also a `NetworkError`.

## Going further

- [The HTTP model](http-model.md): the next layer up. What an HTTP message is on the wire, and why the server has the
  limits it has.
- [Connect and serve over TCP](connect-and-serve-over-tcp.md): build the bookshelf worker with everything above: accept
  loop, buffered lines, limits, names.
- [UDP, Unix sockets, named pipes and DNS](udp-pipes-and-dns.md): the transports that are not TCP, and how a name
  becomes an address.
- [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md): the full table of what each
  cancelled operation loses.
- Reference: [`hecate.net`](../../reference/net/index.md), [`Stream`](../../reference/net/Stream.md),
  [`hecate.reactor`](../../reference/reactor/index.md).
