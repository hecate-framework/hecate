---
description: What an HTTP message is on the wire, how a connection lives from accept to close, where a message ends, and why every limit of hecate.http has the default it has.
order: 2
---

# The HTTP model

*What does an HTTP request look like on the wire, how does a connection live, and why are the server's limits what they
are?*

You write actions and routes, and the framework turns them into HTTP. That is enough for years. This page is for the
day you read a failing request in a log, tune a limit, or wonder what a proxy does to your traffic. It starts from
the bytes and builds up, and it assumes only the [transport model](transport-model.md) in short: a connection is an
ordered stream of bytes, and a stream does not keep the boundaries of what was written.

## 1. HTTP is a conversation of text messages

HTTP is a rule for what the bytes of a stream mean. One side, the **client**, sends a **request**. The other, the
**server**, sends a **response**. Nothing else is in the protocol: every exchange is one request and one response.

```mermaid
flowchart TD
    A["action, route, filters<br/>your code and hecate.kernel"] --> B["hecate.http<br/>messages, connection, limits"]
    B --> C["hecate.net<br/>streams, TLS"]
    C --> D["TCP"]
```

`hecate.http` speaks HTTP/1.1 ([RFC 9112](https://www.rfc-editor.org/rfc/rfc9112)) and follows the semantics of
[RFC 9110](https://www.rfc-editor.org/rfc/rfc9110): *method*, *target*, *status code*, *field*, *content* and *media
type*. It has no routing, no HTTP/2 and no WebSocket here. HTTPS is the same protocol over a TLS stream, and nothing
else changes ([TLS trust and security](tls-trust-and-security.md)).

## 2. A message, byte by byte

A message is text with a fixed shape: a **start line**, then **fields** (one `Name: value` per line), then an empty
line, then the **content**, if any. Lines end with a carriage return and a line feed (`\r\n`, written CRLF). The start
line and the fields together are the [head](../../reference/glossary.md#http) of the message.

```mermaid
flowchart TD
    S["start line<br/>GET /books/9780441172719 HTTP/1.1"] --> F["fields<br/>Host: localhost<br/>Connection: close"]
    F --> E["empty line<br/>CRLF"]
    E --> C["content<br/>optional"]
```

The script below does what `curl` would do, with no HTTP library on the client side: it writes the bytes of a request to
a socket and prints what the server writes back, with the line ends made visible. The server is an
`http.Server` whose action answers a book title or a 404.

<!-- example: examples/bookshelf-network/tour/wire_exchange.lua -->
```lua
-- HTTP as bytes: what a client writes and what the server answers. Run it from
-- the project directory: `hecate run tour/wire_exchange.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

local BOOKS = { ["9780441172719"] = "Dune" }

-- The action answers a request: the title of a book, or a 404.
local function action(request)
  local isbn = request.path:match("^/books/(%d+)$")
  if isbn and BOOKS[isbn] then
    return http.Response(200, { content = BOOKS[isbn] })
  end
  return http.Response(404, { content = "no such book" })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local port = listener:local_address().port

  -- A request is a start line, fields, an empty line and the content.
  print(wire.visible(wire.converse(port, table.concat({
    "GET /books/9780441172719 HTTP/1.1\r\n",
    "Host: localhost\r\n",
    "Connection: close\r\n",
    "\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Content-Length: 4\r\n
  -- Connection: close\r\n
  -- \r\n
  -- Dune

  -- Two requests sent at once on one connection are answered in order, and
  -- the connection stays open between them. The first answer ends where its
  -- `Content-Length` says: after `Dune`.
  print(wire.visible(wire.converse(port, table.concat({
    "GET /books/9780441172719 HTTP/1.1\r\nHost: localhost\r\n\r\n",
    "GET /books/0 HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Content-Length: 4\r\n
  -- \r\n
  -- DuneHTTP/1.1 404 Not Found\r\n
  -- Content-Length: 12\r\n
  -- Connection: close\r\n
  -- \r\n
  -- no such book

  server:shutdown()
  reactor.join(serving)
end)
```

Read the first print. The request is four lines: `GET` is the **method** (what to do), `/books/9780441172719` the
**target** (what to do it to), `HTTP/1.1` the version. `Host` is required in HTTP/1.1, because one server can host many
names. The response starts with `HTTP/1.1 200 OK`: a **status code** (200, "it worked") and a reason phrase. Then
fields, the empty line, and the content `Dune`. The server also sends a `Date` field, which the helper drops because it
changes at every run. The helper itself is small, and worth reading once:

<!-- example: examples/bookshelf-network/src/shelfnet/wire.lua -->
```lua
--- Helpers to talk HTTP as bytes, the way a client that is not an HTTP
--- library would: write bytes to a socket, read what comes back.
local net = require("hecate.net")

local wire = {}

--- Writes `bytes` to the server on `port` and returns everything that comes
--- back until the server closes the connection.
---@param port integer
---@param bytes string
---@return string
function wire.converse(port, bytes)
  local connection <close> = net.connect("127.0.0.1", port)
  connection:write(bytes)
  local received = {}
  while true do
    local chunk = connection:read()
    if chunk == nil then break end
    received[#received + 1] = chunk
  end
  return table.concat(received)
end

--- Makes the line ends of a message visible, and drops its `Date` field,
--- which changes at every run.
---@param message string
---@return string
function wire.visible(message)
  local text = message:gsub("Date: [^\r]*\r\n", "")
  return (text:gsub("\r\n", "\\r\\n\n"))
end

--- The status line of a response, without its line end.
---@param message string
---@return string?
function wire.status(message)
  return message:match("^HTTP/1.1 ([^\r]*)\r\n")
end

return wire
```

The second print shows two facts at once. Both requests were written in one go on one connection, and the answers came
back in order: the 200, then the 404. This is **pipelining** ([RFC 9112](https://www.rfc-editor.org/rfc/rfc9112)
section 9.3.2): the first answer is immediately followed by the second, with nothing between them but its
`Content-Length: 4`. The connection stayed open between the two requests, because HTTP/1.1 connections are
[persistent](../../reference/glossary.md#http) unless a side says `Connection: close`, as the second request does.

## 3. Where does the content end?

A stream has no message boundaries, so each message has to say where its content ends. There are two ways. With a
`Content-Length` field, the content is exactly that many bytes (as above). When the sender does not know the length yet
(it streams a long list, say), it uses `Transfer-Encoding: chunked`: the content is sent in **chunks**, each one its size
in hexadecimal, a CRLF, its bytes and a CRLF. A chunk of size `0` ends it.

<!-- example: examples/bookshelf-network/tour/wire_chunked.lua -->
```lua
-- A response whose length is not known in advance is sent in chunks. Run it
-- from the project directory: `hecate run tour/wire_chunked.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

-- An action whose content is a function that writes it piece by piece.
local function action()
  return http.Response(200, {
    content = function(write)
      write("Dune\n")
      write("Emma\n")
    end,
  })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)

  -- Each chunk is its size in hexadecimal, then its bytes; a chunk of size 0
  -- ends the content.
  print(wire.visible(wire.converse(listener:local_address().port, table.concat({
    "GET /titles HTTP/1.1\r\n",
    "Host: localhost\r\n",
    "Connection: close\r\n",
    "\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Transfer-Encoding: chunked\r\n
  -- Connection: close\r\n
  -- \r\n
  -- 5\r\n
  -- Dune
  -- \r\n
  -- 5\r\n
  -- Emma
  -- \r\n
  -- 0\r\n
  -- \r\n
  --

  server:shutdown()
  reactor.join(serving)
end)
```

Notice the `5`, which is the size of `Dune\n`, and the `0` chunk at the end. The empty line after the print is the last
CRLF. The action only gave a function that writes; the server picked the framing from what it was given.

This is the most delicate point of the protocol. If two machines on the path, a proxy and a server for instance,
disagree on where a message ends, an attacker can hide a second request inside the first one: **request smuggling**.
That is why the framing fields belong to the protocol, not to your code. The server sets `Content-Length`,
`Transfer-Encoding` and `Connection`, and replaces those of the action. The client sets `Host`, `Content-Length` and
`Transfer-Encoding` itself, keeps your `Connection` field, and does not reuse a connection after a `Connection: close`
you sent.

## 4. The message model of Hecate

A message is plain data with a few methods, with the vocabulary of RFC 9110.

- `Request` holds a `method`, a `target` (and its `path` and `query`), `fields` and content.
- `Response` holds a `status`, a `reason`, `fields` and content.
- `Fields` holds the header fields of a message.
- `MediaType` parses and formats `Content-Type` values, and `Status` knows reason phrases and which statuses never
  carry content.
- `Cookie` and `SetCookie` parse the `Cookie` field and format `Set-Cookie`, as RFC 6265 asks.

The same classes serve the server and the client. An [action](../../reference/glossary.md#object-model-and-architecture),
the function that serves a request, returns a `Response`; the client returns one too, with its content still on the
wire. `Fields` are case-insensitive, may hold several values for one name, and keep their order. They refuse CR, LF and
NUL in a value, and names that are not tokens, so a smuggled line break never becomes a second field:

<!-- example: examples/bookshelf-network/tour/fields.lua -->
```lua
-- The header fields of a message: case-insensitive names, several values for
-- one name, and a refusal of line breaks in a value. Run it from the project
-- directory: `hecate run tour/fields.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local http = require("hecate.http")

local fields = http.Fields()
fields:add("Set-Cookie", "shelf=poetry")
fields:add("set-cookie", "theme=dark")
print(fields:get("SET-COOKIE"), #fields:get_all("Set-Cookie"))
-- Prints: shelf=poetry	2

-- A line break in a value would end the field and start another one: the
-- classic way to inject a field into a response. `Fields` refuses it.
local ok, err = pcall(fields.set, fields, "X-Note", "one\r\nSet-Cookie: admin=1")
print(ok, core.name(err))
-- Prints: false	ArgumentError
print(#fields:get_all("Set-Cookie"))
-- Prints: 2
```

Notice that `Set-Cookie` is the one field never combined into a single line, which is why `get_all` exists: the
cookies stay two values.

### Content is a stream

The content of a message can be large, so it is a [stream](../../reference/glossary.md#concurrency) read on demand. A
server request and a client response give a `ContentStream`: `read()` returns one chunk at a time, and
`read_content(limit?)` collects the whole content within a bound. The content of a response you build is `nil`, a
string, or a function that writes, which is what makes a response a stream. `http` deals in bytes and never serialises
a response: the `Response` constructor refuses a table, which is for the layer above (the kernel and its schemas). The
client is the exception: the content of a client request may be a table, which the client encodes as JSON.

## 5. The life of a connection

```mermaid
sequenceDiagram
    participant C as client
    participant S as server
    C->>S: connect
    Note over S: accept: one computation per connection
    C->>S: request 1
    Note over S: one scope, one coroutine runs the action
    S->>C: response 1
    C->>S: request 2 (same connection)
    S->>C: response 2
    Note over S: idle_timeout, Connection: close, error or shutdown
    S->>C: close
```

The server builds each layer of the work on a [scope](../../reference/glossary.md#concurrency), the region that owns
the computations forked in it:

1. `serve` runs an accept loop in a scope. Each accepted connection is a computation of that scope, so a slow client
   delays nobody.
2. With TLS, the handshake runs in the connection's own computation, never in the accept loop.
3. The connection reads from the stream in chunks of at most 16 KiB and feeds an incremental parser (llhttp, chosen in
   ADR 0019). It gets events: a head, data, the end of a message.
4. Each request gets its own scope and one [coroutine](../../reference/glossary.md#concurrency) that runs the action.
   Cancelling the scope cancels the action and what it forked.
5. The server writes the response, drains the content the action left unread, and turns to the next request.
   Persistent connections are the default for HTTP/1.1.
6. The connection ends on `Connection: close`, an error, a timeout or a shutdown.

A connection serves its requests one at a time: concurrency comes from connections, not from requests inside one. The
server reads the next bytes only after it has answered every request already parsed. This is
[back-pressure](../../reference/glossary.md#concurrency) again: a client that pipelines faster than the action works
waits in the kernel buffers, not in the memory of the server.

### Errors never leak

An error becomes [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457) problem details, with a fixed text chosen by the
class of the failure. An action failure, a network failure and a parse failure each have their own. The text of the
real error, an address or an error number never reaches the client; the application gets it through `on_error`. This
is a security rule: an error message is data about your server.

### Graceful shutdown

`shutdown(grace_timeout)` stops accepting. It closes the connections that wait for a next request, and lets each
request in flight finish, with `Connection: close`. Only when the [grace period](../../reference/glossary.md#http)
expires are the remaining requests cancelled. Nothing is cut in the middle of an answer unless it is late. A fresh
connection, with no byte of its first request yet, is not closed at once: it has one second, or the grace period when
that is shorter, to start its request, which is then served with `Connection: close`.

## 6. The client's connection pool

Opening a connection costs a round trip, and a TLS handshake costs more. So a client keeps idle connections per
[origin](../../reference/glossary.md#http): the scheme, host and port of a URL. The pool follows a few rules that make
reuse safe:

- An idle connection expires after 30 seconds, before the server's 75, so the client is the one that closes.
- A connection with unread content, or with bytes left after a response, is never returned to the pool.
- A cancelled or failed request drops its connection, because its state is unknown.
- A reused connection may turn out dead before any byte of the response arrived. The request is then retried once, on a
  new connection, when its method is idempotent and its content can be sent again (none, or a string). A POST is never
  repeated: the server may have processed it.

## 7. Why these limits

Every limit exists because an unbounded resource is an attack. A server that accepts a head of any size, or waits
forever for a byte, can be held by one client with a slow connection. The server bounds each stage on its own, because
the attacks differ. The script below runs a server with small limits and sends it four bad requests; the server answers
each with a status and closes:

<!-- example: examples/bookshelf-network/tour/wire_refusals.lua -->
```lua
-- What the server refuses, and the status it answers, for a head that never
-- ends, content over the limit, two lengths and a target of 9000 bytes. Run it
-- from the project directory: `hecate run tour/wire_refusals.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

local function action(request)
  return http.Response(200, { content = request:read_content() })
end

reactor.run(function()
  -- Small limits, so that each refusal comes quickly.
  local server = http.Server(action, { port = 0, head_timeout = 0.3, max_content = 16 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local port = listener:local_address().port

  local requests = {
    -- The head stops before its empty line: the client has gone quiet.
    "GET / HTTP/1.1\r\nHost: localhost\r\n",
    -- 17 bytes of content, the limit is 16.
    "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 17\r\n\r\n" .. ("x"):rep(17),
    -- Two ways to say where the content ends: a request smuggler's tool.
    "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4\r\n"
      .. "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
    -- A target longer than the parser accepts.
    "GET /" .. ("a"):rep(9000) .. " HTTP/1.1\r\nHost: localhost\r\n\r\n",
  }
  for _, request in ipairs(requests) do
    print(wire.status(wire.converse(port, request)))
    -- Prints: 408 Request Timeout
    -- 413 Content Too Large
    -- 400 Bad Request
    -- 414 URI Too Long
  end

  server:shutdown()
  reactor.join(serving)
end)
```

Notice that the server never ran the action for any of them, and that each refusal is a distinct status: `408` for the
quiet client, `413` for the content over the limit, `400` for two lengths at once, `414` for a target of 9000 bytes.
Here is what each setting defends against:

- **The head**: `head_timeout` is a deadline on the whole head, counted from its first byte, plus the parser limits. It
  stops a client that sends one byte per interval (the attack is called slowloris).
- **The wait between requests**: `idle_timeout` closes idle connections that hold descriptors.
- **The content**: `max_content`, `content_timeout` and `request_timeout` stop a huge body and a body that trickles.
- **The response**: `write_timeout` stops a reader that never reads.
- **The unread content**: `drain_timeout` stops a client that keeps a connection busy after the answer.
- **The handshake**: `handshake_timeout`, `max_handshakes` and `max_handshake_bytes` stop a client that stalls the TLS
  handshake.

Two choices deserve a word. The first is the kind of bound on the head and on the content. `head_timeout` is a deadline
on the whole head; `content_timeout` is a timeout between two reads. A head is small, so a time budget for all of it is
fair, and it is the defence against a client that sends a byte at a time. Content may be large and slow legitimately,
so only a stall cuts it. `request_timeout` caps the total time, so a client that sends one byte per read still ends.

The second is `max_connections`, which has no limit by default. A good number depends on the descriptor limit of the
process, which the deployment sets, and on whether a proxy caps connections upstream. Rather than guess, the server
stays bounded by the descriptor limit, `idle_timeout` and `head_timeout`, and the guide says to set it. When the accept
loop meets descriptor exhaustion (`EMFILE`, `ENFILE`) or any other accept failure, connections in service keep being
served. The loop backs off from 50 ms to 1 s and resumes by itself, and reports the burst once.

### Why these defaults

The values follow what common servers (nginx, Apache, Node, Go) choose:

- `max_content` is 1 MiB. An action that needs more asks for it, so no endpoint accepts uploads by accident.
- `head_timeout` and `content_timeout` are 60 seconds, and `request_timeout` is 300.
- `idle_timeout` is 75 seconds, the value of nginx. A proxy in front of hecate should use a shorter one.
- `backlog` is 128, and the port is 8080.
- The parser limits are 8 KiB for a target and a field, 100 fields and 64 KiB for a head.
- The default host is `127.0.0.1`. Exposing the server is an explicit act.

A default is a statement about the typical case. The values are safe, not tuned: measure your own workload before you
raise one.

> [!NOTE] See more: setting the limits
> [Set limits, timeouts and TLS on the HTTP server](../ship-it/http-limits-timeouts-and-tls.md) shows how to set each
> option, in code and in configuration, and which values to check before going to production.

## 8. Strictness

The parser accepts HTTP/1.0 and HTTP/1.1 and nothing else. It refuses what RFC 9112 calls dangerous when two readers
could disagree on where a message ends: a `Content-Length` together with `Transfer-Encoding` (the third refusal of the
script), several `Content-Length` values, and a request line without a version. These are the bases of request
smuggling. Where llhttp is stricter than the RFC, hecate keeps the stricter behaviour. Forms follow the same principle:
a malformed percent sequence is refused instead of being guessed at. The `Host` field must be a single valid host and
port, and an absolute-form target is accepted only when its authority equals `Host`.

## 9. What the server and the client do not do

- No per-request timeout for actions: an action that never returns holds its connection.
- A client that disconnects while its action runs is not detected until the next write.
- No limit on the number of requests per connection.
- `Transfer-Encoding: gzip, chunked` is read as chunked and not decompressed.
- The client has no proxy support, compression or cookie jar, and no hook to filter addresses.
- No HTTP/2.

## Going further

- [The transport model](transport-model.md): what builds under this page: streams, back-pressure and cancellation.
- [Serve HTTP](../handle-real-traffic/serve-http.md): run an `http.Server` and its actions in a real application.
- [Set limits, timeouts and TLS on the HTTP server](../ship-it/http-limits-timeouts-and-tls.md): put the limits of
  section 7 to work before production.
- [Connect and serve over TCP](connect-and-serve-over-tcp.md): the same ideas one level down, with a protocol of your
  own.
- [TLS trust and security](tls-trust-and-security.md): what changes when the stream under HTTP is encrypted.
