---
description: Write a small TCP server and its client with hecate.net - a line protocol for a bookshelf worker, the accept loop, buffered lines, limits, connection errors and the options of connect and listen.
order: 3
---

# Connect and serve over TCP

*How do I write a server of my own, and a client for it, on a plain TCP connection?*

HTTP is not the only conversation worth having. A worker that answers questions about the shelf, an importer that
feeds it, a small tool that talks to a database: they all start from a connection and a few rules about what the bytes
mean. This page builds one, the **bookshelf worker**, from the first line of the protocol to a server that handles
several clients at once, with `hecate.net`.

> [!NOTE] See more: what a connection is
> A TCP connection joins two programs with an ordered flow of bytes, identified by an address and a port. It keeps the
> order of the bytes but not the boundaries of your writes, so a protocol must say where a message ends. [The transport
> model](transport-model.md) explains the connection, the stream, and why every call that waits *suspends* the running
> coroutine instead of calling you back. Every call below that waits does so, and runs inside `reactor.run`.

## 1. Design the protocol first

Before any code, decide what the two sides say. The worker speaks one line per question and one line per answer:

```mermaid
sequenceDiagram
    participant C as client
    participant W as worker
    C->>W: FIND 9780441172719
    W->>C: OK Dune
    C->>W: FIND 9780000000000
    W->>C: NONE
    C->>W: LIST
    W->>C: ERR expected FIND <isbn>
```

The framing is the line: a request ends at the first line feed, and so does an answer. `FIND <isbn>` is answered by
`OK <title>` or `NONE`; anything else by `ERR <reason>`. A text protocol like this one is easy to read in a terminal
and to test. It also has a trap that every line protocol shares: a peer that never sends a line feed. The worker below
bounds the line at 64 bytes.

## 2. The worker

`shelfnet` is the module of the example project. Its functions are the answer to one line, the service of one
connection, the accept loop, and the client call:

<!-- example: examples/bookshelf-network/src/shelfnet/init.lua -->
```lua
--- A line protocol for a bookshelf worker: one line asks, one line answers.
---
--- `FIND <isbn>` is answered by `OK <title>` or `NONE`; anything else is
--- answered by `ERR <reason>`. Lines end with a line feed.
local reactor = require("hecate.reactor")
local core = require("hecate.core")
local net = require("hecate.net")

local shelfnet = {}

--- The longest request line a worker reads, in bytes.
shelfnet.MAX_LINE = 64

--- The titles of a shelf, by ISBN.
---@alias shelfnet.Catalogue table<string, string>

--- A connection of any transport: TCP, a Unix socket or TLS.
---@alias shelfnet.Connection
---| hecate.net.TcpStream
---| hecate.net.PipeStream
---| hecate.net.TlsStream

--- The answer to one request line.
---@param catalogue shelfnet.Catalogue
---@param line string
---@return string
function shelfnet.answer(catalogue, line)
  local isbn = line:match("^FIND (%d+)$")
  if isbn == nil then return "ERR expected FIND <isbn>" end
  local title = catalogue[isbn]
  if title == nil then return "NONE" end
  return "OK " .. title
end

--- Serves one connection until the client closes its end.
---@param connection shelfnet.Connection
---@param catalogue shelfnet.Catalogue
function shelfnet.serve_connection(connection, catalogue)
  local peer <close> = connection
  local reader = peer:reader({ limit = shelfnet.MAX_LINE })
  local writer = peer:writer()
  while true do
    local ok, line = pcall(reader.read_line, reader)
    if not ok then
      -- A line over the limit: answer, then drop the client.
      if not core.is_instance_of(line, core.ProtocolError) then error(line, 0) end
      writer:write("ERR line too long\n")
      writer:flush()
      return
    end
    if line == nil then return end -- the client closed its end
    writer:write(shelfnet.answer(catalogue, line) .. "\n")
    writer:flush()
  end
end

--- Accepts connections for ever and serves each in a computation of its own,
--- so a slow client never delays the others. Cancel its future to stop it.
---@param listener hecate.net.TcpListener
---@param catalogue shelfnet.Catalogue
function shelfnet.serve(listener, catalogue)
  while true do
    reactor.fork(shelfnet.serve_connection, listener:accept(), catalogue)
  end
end

--- Asks for one ISBN on a connection and returns the answer line.
---@param reader hecate.net.BufferedReader
---@param writer hecate.net.BufferedWriter
---@param isbn string
---@return string
function shelfnet.find(reader, writer, isbn)
  writer:write("FIND " .. isbn .. "\n")
  writer:flush()
  return (assert(reader:read_line(), "the worker closed the connection"))
end

return shelfnet
```

Four points of the code are worth reading slowly.

- `answer` knows nothing about the network: it turns a line into a line, so a unit test needs no socket.
- `serve_connection` takes a connection as `<close>`: whatever happens, error or cancellation, it is closed when the
  function ends. It wraps the stream in a buffered reader and writer. `peer:reader({ limit = 64 })` makes
  `read_line` raise a `ProtocolError` when a line is longer than 64 bytes, and the worker answers and drops that client.
- `read_line` returns `nil` when the client closed its end cleanly. That is the normal way a conversation ends.
- `serve` loops on `accept` and forks **one coroutine per connection**, so a slow client delays nobody. It never
  returns: to stop it, cancel the future that `fork` returned.

## 3. Run it

The script `tour/lookup.lua` starts the worker on a free port and talks to it. Run it from the project directory with
`hecate run tour/lookup.lua`.

<!-- example: examples/bookshelf-network/tour/lookup.lua -->
```lua
-- A bookshelf worker over TCP: it answers one line with one line. Run it from
-- the project directory: `hecate run tour/lookup.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local catalogue = {
  ["9780441172719"] = "Dune",
  ["9780141439587"] = "Emma",
}

reactor.run(function()
  -- Port 0 asks the system for a free port; `local_address` tells which.
  local listener <close> = net.listen("127.0.0.1", 0)
  local address = listener:local_address()
  print(address.ip, address.port > 0, address.family)
  -- Prints: 127.0.0.1	true	inet

  local serving = reactor.fork(shelfnet.serve, listener, catalogue)

  local client <close> = net.connect("127.0.0.1", address.port)
  local reader, writer = client:reader(), client:writer()
  print(shelfnet.find(reader, writer, "9780441172719"))
  -- Prints: OK Dune
  print(shelfnet.find(reader, writer, "9780000000000"))
  -- Prints: NONE

  -- A request the protocol does not know is answered, not ignored.
  writer:write("LIST\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: ERR expected FIND <isbn>

  -- A line longer than the worker accepts ends the conversation.
  writer:write(("9"):rep(200) .. "\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: ERR line too long
  print(reader:read_line())
  -- Prints: nil

  serving:cancel()
end)
```

The first print shows what `listen` bound: port `0` asks the system for a free port, and `local_address()` tells which
one (`address.port` is a number above zero here; yours differs). The family `inet` means IPv4.

Then the conversation. `FIND` answers with the title and with `NONE`; a request the protocol does not know is answered,
not ignored. The last request is 200 digits: the reader's limit raised, the worker answered `ERR line too long`, and
closed the connection, which is why the next read is `nil`, the end of the stream.

## 4. Connect

`net.connect(host, port, options?)` opens a connection and returns a `TcpStream`. The host may be a name or a numeric
address. A name has to be resolved to addresses first, and a machine may have several (IPv4 and IPv6). `connect` tries
them in the order the resolver gives, as RFC 8305 ("Happy Eyeballs") recommends:

- the next attempt starts after 250 milliseconds, or at once when an attempt fails;
- the first attempt to connect wins;
- the attempts that lose are cancelled.

The options are `nodelay` (default `true`: small writes leave at once instead of waiting to be merged), `keepalive`
(default `false`), `keepalive_delay` and `family` (`"inet"` or `"inet6"`). An unknown option raises `ArgumentError`
before anything is resolved.

When no address connects, `connect` raises a `reactor.TransportError`. Its message names the host and the addresses
tried. A connection to a port without a listener is the common case:

<!-- example: examples/bookshelf-network/tour/connect_refused.lua -->
```lua
-- What a client reads when nobody listens. Run it from the project directory:
-- `hecate run tour/connect_refused.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  -- A port that was free a moment ago, and has no listener now.
  local listener = net.listen("127.0.0.1", 0)
  local port = listener:local_address().port
  listener:close()

  local ok, err = pcall(net.connect, "127.0.0.1", port)
  ---@cast err any
  print(ok, core.is_instance_of(err, reactor.TransportError))
  -- Prints: false	true
  print(err.context.errno, err.context.host, err.context.port == port)
  -- Prints: ECONNREFUSED	127.0.0.1	true
  print(#err.context.attempts, err.context.attempts[1].address)
  -- Prints: 1	127.0.0.1

  -- An option that does not exist is refused before anything is resolved.
  local mistyped, refusal = pcall(net.connect, "127.0.0.1", port, { timeout = 5 })
  print(mistyped, core.name(refusal))
  -- Prints: false	ArgumentError
end)
```

Notice `context.errno`: `ECONNREFUSED` is the libuv name of "nobody listens at this address". `context.attempts` lists
every address tried with its own errno (one here). The third print is a mistake of the programmer, not of the network,
and it raises a different class of error: `ArgumentError`, a [precondition](../../reference/glossary.md#object-model-and-architecture)
broken by the caller.

## 5. Read and write

In practice you wrap a stream in a buffered reader and a buffered writer, one of each per stream:

```lua
local reader, writer = stream:reader(), stream:writer()
```

The reader and the writer offer these calls:

- `reader:read_line()` returns one line without its line ending. It returns `nil` when the stream ended cleanly before
  any byte of a new line.
- `reader:read_until(delimiter)` returns the bytes before a delimiter.
- `reader:read_exact(count, limit)` returns exactly `count` bytes, or raises `EndOfStreamError` when the stream ends
  first. The bytes received stay in the reader (`context.buffered`).
- `writer:write(data)` adds to a buffer. Nothing is guaranteed to leave the process until `writer:flush()` returns.

Pass `limit` to `read_exact` when `count` comes from the [peer](../../reference/glossary.md#concurrency), the other end
of the connection: a hostile peer then cannot make you buffer without bound. Lines and records are limited to 65536
bytes by default, and a longer one raises `ProtocolError`; pass `{ limit = n }` to `stream:reader()` to change it, as
the worker did.

> [!TIP] One reader per stream
> `stream:reader()` creates a new reader each time. Two readers over one stream would split its bytes between them.
> Create one reader per stream and keep it.

You can also call `stream:read(max)` and `stream:write(data)` directly. `write` accepts all of `data` or raises. It
never returns a partial count.

## 6. Close with `<close>`

Streams, listeners, readers and writers implement the Lua 5.5 `<close>` protocol. Declare them as
`local stream <close> = ...`, and they are closed when the block ends, even on an error or a cancellation. `close` is
idempotent. Closing a reader or a writer does not close the stream under it. Closing a writer flushes what it still
buffers, within `close_timeout` (5 seconds by default), and raises if the flush fails or times out. After `close`, any
use raises `reactor.TransportError` with `context.errno` set to `EBADF`.

## 7. Serve

`net.listen(host, port, options?)` binds an address and returns a `TcpListener`. `listener:accept()` suspends until a
client connects and returns a `TcpStream`. The accept loop of `shelfnet.serve` is the idiom: `accept`, fork, repeat.
Cancelling an `accept` keeps the listener and the connections already queued in it, which is how a loop is stopped
cleanly.

The options of `listen` are those of `connect`, plus `backlog` (default 128, the number of connections the system
queues while your loop is busy) and `reuseport`.

> [!NOTE] One name, several addresses
> `net.listen("localhost", port)` binds every address the resolver lists, usually `127.0.0.1` and `::1`, on the same
> port. `accept` takes connections from all of them. An address the machine cannot bind (no IPv6, for instance) is
> skipped. Pass a numeric address, or `family`, to bind just one. A production service passes a numeric address: a name
> that binds every address widens the listening surface.

> [!WARNING] `reuseport` is not usable yet
> `reuseport = true` lets several processes listen on one port. It raises `TransportError` with `ENOTSUP` today,
> because luv 1.53 does not expose it for TCP (OQ-43). Check `reactor.supports_reuseport()` first. See [Multi-process
> serving](../ship-it/multi-process-serving.md) for the strategy that works today.

## Going further

- [The transport model](transport-model.md): back-pressure, half-close, buffering and cancellation: what the calls above
  do when the peer is slow or silent.
- [UDP, Unix sockets, named pipes and DNS](udp-pipes-and-dns.md): the same worker over a local socket, datagrams
  instead of streams, and what resolving a name really does.
- [TLS client and server](tls-client-and-server.md): encrypt this very conversation, and refuse servers you cannot
  trust.
- [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md): bound every call of this
  page with `reactor.deadline`.
- Reference: [`hecate.net`](../../reference/net/index.md), [`TcpStream`](../../reference/net/TcpStream.md),
  [`TcpListener`](../../reference/net/TcpListener.md).
