---
description: How a name becomes an address (DNS), when to choose UDP datagrams over a TCP stream, and how to serve a local Unix socket or Windows named pipe - with a bookshelf notifier and the same worker over a local socket.
order: 4
---

# UDP, Unix sockets, named pipes and DNS

*What if the other end is not a TCP server I reach by number: a host name, a datagram, a program on my own machine?*

[Connect and serve over TCP](connect-and-serve-over-tcp.md) used the most common transport. This page covers the three
others that `hecate.net` offers, in the order you meet them: first how a **name** becomes an address (every other
transport needs that), then **UDP**, which sends messages instead of a stream, then **local sockets**, which stay on one
machine. Each is introduced before it is used.

All the calls below that wait suspend the running [coroutine](../../reference/glossary.md#concurrency): it pauses and
lets the others run. Run them inside `reactor.run`.

## 1. DNS: from a name to an address

The network moves packets between **addresses**: `127.0.0.1` (IPv4) or `::1` (IPv6). People use **names**:
`library.example`. The **Domain Name System** (DNS) is the phone book that maps one to the other. Asking it is called
*resolving* a name. One name may have several addresses, of both kinds, and the answer comes in the order the system's
resolver chooses.

```mermaid
sequenceDiagram
    participant A as your code
    participant R as reactor
    participant P as thread pool
    participant D as resolver
    A->>R: net.resolve("localhost")
    R->>P: look it up (a thread, not the reactor)
    P->>D: ask the system
    D-->>P: 127.0.0.1, ::1
    P-->>R: addresses
    R->>A: resume with the list
```

The lookup is a blocking call of the operating system, so the reactor runs it on the libuv **thread pool** and resumes
your coroutine with the result: the other coroutines are not held. `net.resolve(host, options?)` returns a list of
`{ ip, family }` in the resolver's order, never empty. The option `family` (`"inet"` or `"inet6"`) keeps one kind.

<!-- example: examples/bookshelf-network/tour/resolve.lua -->
```lua
-- DNS: a name becomes numeric addresses, in the order of the resolver. Run it
-- from the project directory: `hecate run tour/resolve.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  for _, address in ipairs(net.resolve("localhost", { family = "inet" })) do
    print(address.ip, address.family)
    -- Prints: 127.0.0.1	inet
  end

  -- Connecting does it for you: the host of `net.connect` may be a name.
  local listener <close> = net.listen("127.0.0.1", 0)
  local client <close> = net.connect("localhost", listener:local_address().port, { family = "inet" })
  print(client:peer_address().ip)
  -- Prints: 127.0.0.1
end)
```

The first print is the list for `localhost`, restricted to IPv4. The second shows that you rarely call `resolve`
yourself for TCP: the host of `net.connect` may be a name, and `connect` resolves it first. You call it when an API
takes numeric addresses only, as UDP does below.

When a name does not resolve, `resolve` raises a `reactor.TransportError`. Its message and `context.host` carry the
name, and `context.errno` is the resolver's code, for example `EAI_NONAME` ("no such name"). Two limits to know. The
thread pool has four threads by default, so many slow resolutions can queue behind each other. And there is no cache:
each call asks again. Bound a resolution with `reactor.deadline` like any other call; a cancelled resolution returns at
once, and its late result is discarded.

## 2. UDP: messages, not a stream

TCP builds a connection and guarantees that every byte arrives, once, in order. That guarantee costs a handshake, and
it makes a late packet hold up everything behind it. **UDP** ([RFC 768](https://www.rfc-editor.org/rfc/rfc768)) gives
up the guarantee and the connection. You send a **datagram**: one self-contained message to an address and a port. It
may arrive, arrive twice, arrive out of order, or not arrive, and nobody tells you.

- Choose TCP when every byte matters and order matters: a conversation, a file, HTTP.
- Choose UDP for small, independent messages where the latest matters more than all of them, or where you handle loss
  yourself: a notification, a heartbeat, a metric, a name lookup.

```mermaid
flowchart LR
    subgraph TCP
    A1["client"] -- "connect, then a stream<br/>ordered, retransmitted" --> B1["server"]
    end
    subgraph UDP
    A2["sender"] -- "datagram<br/>no connection, no promise" --> B2["receiver"]
    end
```

The key difference for your code is the **boundary**. A stream does not keep the boundaries of your writes; a datagram
always does. Three `send_to` calls are three datagrams, and three `receive_from` calls return exactly those three. The
bookshelf notifier below hears about every book the importer adds:

<!-- example: examples/bookshelf-network/tour/datagrams.lua -->
```lua
-- UDP: a notifier hears about every book added to the shelf. Each datagram is
-- one message; none is split or merged with another. Run it from the project
-- directory: `hecate run tour/datagrams.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local notifier <close> = net.bind_udp("127.0.0.1", 0)
  local importer <close> = net.bind_udp("127.0.0.1", 0)
  local target = notifier:local_address().port

  -- `send_to` takes a numeric address: resolve a name first with `net.resolve`.
  for _, isbn in ipairs({ "9780441172719", "9780141439587", "9780156001311" }) do
    importer:send_to("127.0.0.1", target, "added " .. isbn)
  end
  for _ = 1, 3 do
    local payload, from = notifier:receive_from()
    print(payload, from.ip, from.port == importer:local_address().port)
    -- Prints: added 9780441172719	127.0.0.1	true
    -- added 9780141439587	127.0.0.1	true
    -- added 9780156001311	127.0.0.1	true
  end
end)
```

`net.bind_udp(host, port, options?)` binds a `UdpSocket` to the first address `host` resolves to; port `0` picks a free
port, and the only option is `family`. Notice the print: each `receive_from` returned one payload and the address of its
sender as `{ ip, port, family }`, which is how the receiver could answer. `send_to(host, port, data)` puts the
destination first, like `net.connect`, and takes a **numeric address only**. A host name raises `ArgumentError`, whose
message points to `net.resolve`: a datagram has no connection, so there is no second address to retry on. You choose
the address. A payload may be empty.

A UDP socket serves one `receive_from` at a time; a second concurrent call raises `StateError`. A cancelled
`receive_from` loses no datagram; a cancelled `send_to` closes the socket (the same rules as streams, see [the
transport model](transport-model.md)).

> [!WARNING] Do not assume delivery
> UDP reports nothing: a datagram may be lost, duplicated or reordered, and `send_to` returning only means the
> operating system accepted it. A receiver that does not read fast enough has the excess dropped by the kernel, and
> the sender is not told. `hecate.net` adds no retransmission, acknowledgement or ordering: build them above UDP, or
> use TCP. A datagram is never delivered in part: one too large for the receive buffer (65536 bytes, more than any
> UDP payload) is discarded and `receive_from` raises `TransportError` with `errno` `EMSGSIZE`; the socket stays open.
> Size your datagrams below the path MTU (about 1200 bytes is safe on the internet). `::` is dual-stack on Linux and
> macOS, and IPv6 only on Windows by default, with no option to change it.

## 3. Local sockets: a stream that never leaves the machine

Two programs on one machine, a worker and the program that supervises it, do not need an address on the network. A
**Unix-domain socket** is a stream like TCP, with an address that is a **path in the file system** instead of a number.
On Windows the same idea is a **named pipe**, whose path has the form `\\.\pipe\name`. Its advantages: nothing outside
the machine can reach it, the file's permissions say who may connect, and it skips the network layers.

Because it is a stream, the API is the one of TCP. The worker of the previous page serves it without a change:

<!-- example: examples/bookshelf-network/tour/local_socket.lua -->
```lua
-- A Unix-domain socket (a named pipe on Windows): the stream API is the one of
-- TCP, so the worker of `tour/lookup.lua` serves it unchanged. Run it from the
-- project directory: `hecate run tour/local_socket.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local WINDOWS = package.config:sub(1, 1) == "\\"
local name = ("shelf-%x-%d"):format(os.time(), math.random(0, 1 << 30))
local path = WINDOWS and ("\\\\.\\pipe\\" .. name)
  or ((os.getenv("TMPDIR") or "/tmp") .. "/" .. name .. ".sock")

reactor.run(function()
  -- The path must not exist; `mode` says who may connect (default: the owner).
  local listener <close> = net.listen_pipe(path, { mode = "owner" })
  local serving = reactor.fork(function()
    while true do
      reactor.fork(shelfnet.serve_connection, listener:accept(), { ["9780441172719"] = "Dune" })
    end
  end)

  local client <close> = net.connect_pipe(path)
  print(shelfnet.find(client:reader(), client:writer(), "9780441172719"))
  -- Prints: OK Dune
  print(client:path() == path)
  -- Prints: true
  serving:cancel()
end)
```

`net.listen_pipe(path, options?)` listens and does not suspend. `net.connect_pipe(path)` suspends and returns the
`PipeStream`, which has the API of `TcpStream` (`reader`, `writer`, `shutdown`, `close`...) plus `path()`. The script
printed the worker's answer, then the path of the stream.

> [!NOTE] Not the same as a message pipe
> `PipeStream` is a local stream socket. The [message pipe](../../reference/glossary.md#concurrency) of
> `reactor.ipc`, which carries framed messages between a primary and its workers, is another thing.
> [Run processes and pass connections](../concurrency-and-processes/run-processes-and-pass-connections.md) uses it.

### Options and permissions

- `backlog` is a positive integer, 128 by default. It is ignored on Windows.
- `mode` sets the permissions of the socket file: `"owner"` (the default), `"readable"`, `"writable"` or
  `"readwrite"`. It has no effect on Windows.

Connecting to a Unix-domain socket needs write permission, so `"readable"` is of no use for connecting on POSIX. Use
`"writable"` or `"readwrite"` to let other users connect. On Unix, the socket is created in a private directory with its
final permissions, then linked to your path, so no other user can connect in between. If the file system refuses the
link, the socket is bound directly and restricted right after.

### The path and its leftovers

The path must not exist: binding an existing path fails with `EADDRINUSE`. The listener removes its socket file when it
closes. After a crash, a stale file stays: remove it before you listen again. A process killed at the wrong moment can
also leave an empty directory named `.hs-XXXXXX` next to your socket path; clean these up from time to time:

```sh
find /run/myapp -maxdepth 1 -name '.hs-*' -type d -empty -delete
```

A Windows pipe name is at most 256 characters. A Unix socket path is at most 107 bytes (103 on macOS), the terminating
NUL excluded. A longer path raises `ArgumentError`. On Windows, a stale path after a crash is no problem: the pipe
vanishes with the process.

## Going further

- [Connect and serve over TCP](connect-and-serve-over-tcp.md): back to the worker these transports carry.
- [The transport model](transport-model.md): why `send_to` and `write` are cancelled differently, and how back-pressure
  works for each transport.
- [TLS client and server](tls-client-and-server.md): encrypt a TCP stream; a local socket needs none, since nothing
  leaves the machine.
- [Run processes and pass connections](../concurrency-and-processes/run-processes-and-pass-connections.md): when two
  processes on one machine should pass whole connections, not bytes.
- Reference: [`net.bind_udp`](../../reference/net/functions/bind_udp.md), [`UdpSocket`](../../reference/net/UdpSocket.md),
  [`net.resolve`](../../reference/net/functions/resolve.md),
  [`net.listen_pipe`](../../reference/net/functions/listen_pipe.md),
  [`net.connect_pipe`](../../reference/net/functions/connect_pipe.md).
