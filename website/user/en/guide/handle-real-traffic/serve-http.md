---
description: Understand what a hecate server is - a function called once per request - start the bookshelf on a real socket, read the request, build responses, set cookies, see what an error looks like to the client, and stop the server without dropping a request in flight.
order: 2
---

# Serve HTTP

*How does the bookshelf become a server that real clients can call, and how does it stop without dropping a request?*

So far the bookshelf answered requests sent by a test client, with no socket. Real clients connect to a port and speak
HTTP. This page shows the layer that does that. It is small: one object, `http.Server`, and one idea, the
[action](../../reference/glossary.md#object-model-and-architecture), the function that serves a request. Once you have
that idea, the kernel, the router and your own code are all variations of it. The code is the project
`examples/bookshelf-traffic`.

## A server is a function called once per request

HTTP/1.1 is a conversation in text. A client opens a connection, writes a request (a start line, header fields, maybe
content), and reads a response. The server's job is to read requests off connections, call your code, and write back
the response it returns.

`hecate.http` is that layer, and nothing more. It has no routing and no validation. You give the server **one action**,
a function that takes a `Request` and returns a `Response`, and it calls it for every request.

```mermaid
flowchart TD
    C["client<br/>opens a connection"] --> S["http.Server<br/>reads a request"]
    S --> A["your action<br/>Request in, Response out"]
    A --> S
    S --> W["writes the response<br/>keeps the connection"]
```

The kernel fits the same picture. `application:boot()` returns an action: a function of a request that routes it, runs
the filters, validates the inputs, calls the route's action and serialises the result. A server over a booted
application is just `http.Server(action)`. That is why a test client, which calls this function directly, exercises the
same code as production.

Calls that wait on the network *suspend* the running [coroutine](../../reference/glossary.md#concurrency), Lua's unit
of execution: the coroutine waits, and the reactor runs other coroutines meanwhile. The server runs each action in a
coroutine of its own, so your action may read the content, call a database or call another service without blocking
anyone. Everything runs inside `reactor.run`, which starts the reactor.

> [!NOTE] The native module
> The server, the client and the parser need the native llhttp module (`lua tools/run.lua build-native http`).
> `require("hecate.http")` works without it: the message model, forms and cookies are there. `Server`, `Client` and
> `Parser` are then nil, and `http.available()` returns `false` and the reason.

## The smallest server

Four lines serve `hello` on `127.0.0.1:8080`. Run the file, then ask it from another terminal with
`curl http://127.0.0.1:8080/`.

<!-- example: packages/http/examples/hecate.http.Server.hello.lua -->
```lua
-- The smallest server: it listens on 127.0.0.1:8080 and answers every
-- request with "hello".
local http, reactor = require("hecate.http"), require("hecate.reactor")
local function action() return http.Response(200, { content = "hello\n" }) end
reactor.run(function() http.Server(action, { port = 8080 }):serve() end)
-- Answers: hello
```

At start the server logs one informational record, `http.Server: listening on 127.0.0.1:8080 (loopback only)`, to the
standard error stream through the default logger. Pass your own `logger` (a `hecate.log.Logger`) to replace it.

`http.Server(action, options?)` only creates the server. `server:listen()` binds the address and returns the listener,
and `server:serve(listener?)` accepts connections until the server is shut down. `serve` alone does both.

## Serve the bookshelf

Now the bookshelf. The script `tour/serve.lua` boots the application, wraps its action in a small one of its own,
starts a server on a free port, and calls it with the HTTP client. Run it with `hecate run tour/serve.lua`.

<!-- example: examples/bookshelf-traffic/tour/serve.lua -->
```lua
-- Serves the bookshelf over a real socket: the booted application is an
-- action, a wrapper adds a cookie, and a shutdown waits for the request in
-- flight. Run it from the project directory: `hecate run tour/serve.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

reactor.run(function()
  -- `boot` decides everything that can be decided before the first request
  -- and returns the action of the application: a function of a request.
  local application = bookshelf.application({ signals = false })
  local serve = application:boot()

  -- An action wraps another one. This one remembers the last book a client
  -- looked at in a cookie, and answers two paths of its own.
  local function action(request)
    if request.path == "/last" then
      local last = request:cookies().last_book
      return http.Response(200, { content = "last book: " .. tostring(last) })
    elseif request.path == "/slow" then
      reactor.sleep(0.2)
      return http.Response(200, { content = "finished" })
    elseif request.path == "/boom" then
      error(core.Error("the shelf is on fire: /srv/secret/path"))
    end
    local response = serve(request)
    local book = request.path:match("^/books/(%d+)$")
    if book and response.status == 200 then
      response:set_cookie(http.SetCookie({
        name = "last_book", value = book, path = "/", http_only = true, same_site = "Lax",
      }))
    end
    return response
  end

  local server = http.Server(action, {
    port = 0,
    -- The server logs a failure of an action, then calls `on_error`.
    on_error = function(err)
      print("on_error saw: " .. err.message)
      -- Prints: on_error saw: the shelf is on fire: /srv/secret/path
    end,
  })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local base = "http://127.0.0.1:" .. listener:local_address().port
  local client <close> = http.Client()
  local bearer = { Authorization = "Bearer s3cret" }

  local health = client:get(base .. "/health")
  print(health.status, health:read_content())
  -- Prints: 200	{"status":"ok"}

  client:post(base .. "/authors", { name = "Frank Herbert" }, { fields = bearer }):read_content()
  local dune = { title = "Dune", isbn = "9780441172719", author_id = 1 }
  client:post(base .. "/books", dune, { fields = bearer }):read_content()

  -- A cookie goes out in a `Set-Cookie` field and comes back in `Cookie`.
  local shown = client:get(base .. "/books/1")
  print(shown.fields:get("Set-Cookie"))
  -- Prints: last_book=1; Path=/; HttpOnly; SameSite=Lax
  local last = client:get(base .. "/last", { fields = { Cookie = "last_book=1" } })
  print(last:read_content())
  -- Prints: last book: 1

  -- A failure of the action never reaches the client: it gets a generic 500.
  local boom = client:get(base .. "/boom")
  print(boom.status, json.encode(boom:read_json(), { pretty = true, canonical = true }))
  -- Prints: 500	{
  --   "detail": "The server could not process the request.",
  --   "status": 500,
  --   "title": "Internal Server Error",
  --   "type": "about:blank"
  -- }

  -- A graceful shutdown: the request in flight finishes, then the server
  -- returns.
  local slow = reactor.fork(function()
    local other <close> = http.Client()
    local response = other:get(base .. "/slow")
    return { response.status, response.fields:get("Connection"), response:read_content() }
  end)
  reactor.sleep(0.05)
  server:shutdown(5)
  reactor.join(serving)
  local finished = reactor.join(slow)
  print(finished[1], finished[2], finished[3])
  -- Prints: 200	close	finished
  application.container:close()
end)
```

Read it in order.

`application:boot()` does everything that can be decided before the first request, and returns the action. The `signals`
option is `false` here because the script handles its own ending (see "Stop the server").

The wrapper is an action that calls another one. Notice what it uses of the request: `request.path`,
`request:cookies()`, and what it builds: `http.Response(status, { content = ... })`. A request has `method`, `target`
(the raw request target), its parts `path` and `query`, `fields` (a case-insensitive `Fields` object), `peer_address()`,
`cookies()` and `media_type()`, and methods that read the content, which the next pages use. `path` and `query` are
raw: not percent-decoded and not normalised.

The first print shows `{"status":"ok"}`: the health route answered through a real socket, with the bytes you could see
with `curl`.

### Choose the address

The default host is `127.0.0.1`: the server is reachable from this machine only. To serve every interface, say so
with `http.Server(action, { host = "0.0.0.0", port = 8080 })`. Use `"::"` for IPv6. The host must be a numeric
address: a name raises an `ArgumentError`, because a name can resolve to several addresses. The default port is 8080,
and port `0` picks a free port, which `listener:local_address().port` tells you, as the script does.

> [!WARNING] The default is loopback on purpose
> A server that starts on every interface by default is exposed by accident. In a container the server must listen on
> `"0.0.0.0"`: with the default, `docker run -p 8080:8080` publishes a port that nothing answers, and the symptom from
> the host is a connection that is reset or closed at once.

### Know the defaults

- Request content is limited to 1 MiB (`max_content`). More is a 413, before your action runs when the length is
  declared.
- `request_timeout` is 300 seconds for a whole request.
- There is no timeout on the action and no limit on the number of connections.

Every limit and its default is in [the limits page](../ship-it/http-limits-timeouts-and-tls.md) and in
`Server.DEFAULTS`.

## Build a response

`http.Response(status, options?)` creates a response. The options are `fields` (a `Fields` object), `content` and
`reason`. The content is `nil` (no content), a string (the bytes, sent with `Content-Length`), or a function
`content(write, flush)` that streams (see [Stream HTTP content](stream-http-content.md)).

`http` handles bytes only and never serialises. A table as content raises an `ArgumentError`: encode it yourself with
`json.encode` and set `Content-Type`. (Inside the kernel you return a table and the framework does that for you, with
the schema of the route.) Build the fields from a table or from a `Fields` object:

```lua
local fields = http.Fields({ ["Content-Type"] = "text/plain" })
fields:add("Cache-Control", "no-store")
return http.Response(200, { fields = fields, content = "ready" })
```

`Fields` raises an `ArgumentError` for a name that is not a token, and for a value with CR, LF, NUL or another control
character (HTAB is allowed). A response that is not valid, such as a status outside 100 to 599, becomes a 500.

The server sets some things itself:

- It never sends content for `HEAD`, 1xx, 204, 205 and 304. A 205 goes out with `Content-Length: 0`.
- It sets `Content-Length`, `Transfer-Encoding` and `Connection`, and replaces yours. For a streamed content, a
  `Content-Length` you set is the length you promise: when the function writes another number of bytes, the server cuts
  the content and closes the connection. A 304 keeps a `Content-Length` you set.
- It adds a `Date` field when the response has none.

## Answer errors with problem details

An error response is [problem details](../../reference/glossary.md#http): a JSON object of
[RFC 9457](https://www.rfc-editor.org/rfc/rfc9457), with the media type `application/problem+json`.
`http.problem.response(status, detail?)` builds one. Its `type` is `about:blank` and its `title` the reason phrase of
the status. The status must be from 400 to 599.

When an action raises an error, the server answers with generic problem details, chosen by the class of the error. The
last request of the script shows it: the action raised an error that carried a path, `/srv/secret/path`, and the client
read only `The server could not process the request.`

This is on purpose. **The text of an error never reaches the client**: not a message, not an address, not an error
number. An error of `hecate.http` that carries a client status keeps it (content over the limit is a 413, a malformed
form a 400, a form of another media type a 415). Anything else is a 500. The server logs the failure at the `error`
severity, and then calls `on_error`, which the script uses to show what the operator sees: the whole message.

> [!NOTE] See more: your own problems
> An application of `hecate.kernel` maps the errors of its domain to problem details for you, with a status, a `type` and
> extensions of your own. [Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md)
> shows how to declare and return them.

## Set and read cookies

A cookie is a small value that the server asks the client to send back on its next requests. The wrapper of the script
remembers the last book shown. `request:cookies()` returns a table from name to value. To set a cookie, format a
`Set-Cookie` field with `http.SetCookie` and add it with `response:set_cookie(cookie)`. Each cookie is sent in its own
`Set-Cookie` field.

The print under `shown` is that field: `last_book=1; Path=/; HttpOnly; SameSite=Lax`. Notice the attributes. `HttpOnly`
hides the cookie from scripts of the page. `SameSite=Lax` keeps the browser from sending it on cross-site requests. For a
cookie that identifies a session, also set `secure = true` so that it only travels over HTTPS.

## Stop the server without dropping a request

Stopping a server abruptly cuts the requests in flight, and the clients read a reset connection. `server:shutdown(grace)`
stops it politely and returns once `serve` has returned. It proceeds in order:

1. It stops accepting connections.
2. It closes the idle connections: those that served a request and wait for the next, with no byte of it yet.
3. It lets each request in flight finish, one whose head has partly arrived included. Their answers carry
   `Connection: close`.
4. When the [grace period](../../reference/glossary.md#http) expires (`grace_timeout`, 30 seconds by default), it
   cancels the remaining requests.

The end of the script shows it. A request to `/slow` is in flight, taking 200 milliseconds. The script calls
`shutdown` after 50 milliseconds. The shutdown waits, and the last print shows the slow request finished with a `200`
and `Connection: close`: it was not cut.

`serve` returns only once every connection has ended, so fork it and join it after `shutdown`, as the script does. There
is no `<close>` form for a server: `shutdown` suspends while it waits for the requests, and a `<close>` scope cannot
suspend.

A program stops its server on `SIGINT` or `SIGTERM`. `Application:serve()` does it for you: it handles both signals,
lets the requests in flight finish for `grace_timeout` seconds (the configuration key `server.grace_timeout`), and closes
the container when it returns. That is what `main.lua` of the project calls. When you write the loop yourself, one
computation waits for the signal and `select` returns when it arrives:

<!-- example: packages/http/examples/hecate.http.Server.shutdown.lua -->
```lua
-- Stop a server on SIGINT or SIGTERM: one computation waits for the signal,
-- another serves, and the shutdown gives the requests in flight ten seconds.
-- A `<close>` scope cannot stop a server, because `shutdown` suspends while
-- it waits for them. Here a request stands in for the signal.
local reactor = require("hecate.reactor")
local http = require("hecate.http")

local function action() return http.Response(200, { content = "hello" }) end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local signalled = reactor.fork(reactor.wait_signal, "sigint", "sigterm")
  -- In a program, only the signal ends the wait.
  local finished = reactor.fork(function()
    local client <close> = http.Client()
    print(client:get("http://127.0.0.1:" .. listener:local_address().port .. "/"):read_content())
    -- Prints: hello
  end)
  reactor.select(signalled, finished)
  server:shutdown(10)
  reactor.join(serving)
end)
```

## What the server does for you

- It keeps [persistent connections](../../reference/glossary.md#http) (keep-alive) open for several requests.
- It answers [pipelined](../../reference/glossary.md#http) requests in request order.
- It answers `Expect: 100-continue` when the action first reads the content. Any other expectation is a 417.
- It answers a 400 to an HTTP/1.1 request without exactly one `Host` field, to any request with several `Host` lines, to
  a request target with a fragment (`/a#x`), and to the target `*` with a method other than `OPTIONS`.
- It answers an `Upgrade` or `CONNECT` request with a 501.

The server runs no timeout on your action: an action that never returns holds its connection. Bound it with
`reactor.deadline` inside the action, as
[Set limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md) and
[Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md) explain.

## Send a file named by the client

A route such as `/files/{name}` hands the action a name that the client chose. Never join it to a directory yourself:
`../../etc/passwd` leaves the directory. `http.file.response(root, name, options)` does the checks and builds the
response:

```lua
return http.file.response("public", request.params.name, { download_as = "export.csv" })
```

The name must be relative, with no `..`, NUL byte, backslash, colon or Windows device name, and the real path (symbolic
links followed) must stay inside `root`. A refused name and a missing file give the same `404` problem details, which
names neither. The response carries `Content-Type` (by extension, or `options.content_type`), `Content-Length` and
`X-Content-Type-Options: nosniff`; `download_as` adds `Content-Disposition` with `filename` and `filename*`
([RFC 8187](https://www.rfc-editor.org/rfc/rfc8187)). Choose that name in your code: control characters or invalid UTF-8
in it raise `ArgumentError`. A name with a segment that starts with a dot (`.env`) also gives `404` unless you pass `allow_hidden = true`, and `html`, `svg`, `js` and `xml` files (by extension or by `content_type`) carry `Content-Security-Policy: sandbox`. The file is read whole and bounded by `max_size` (16 MiB). The
check and the read are two steps: keep `root` out of reach of untrusted writers. To write names taken from an archive,
test each with `reactor.fs.is_safe_name(name)` first.

## Going further

- [Filters](filters.md): the next question. Wrap the action of a route to authenticate a request or answer CORS before
  any of your code runs.
- [Handle forms and multipart](handle-forms-and-multipart.md) and [Stream HTTP content](stream-http-content.md): what
  an action does with the content of a request, and how a response is written piece by piece.
- [Use the HTTP client](use-the-http-client.md): the other side. The script above used the client to call the server; the
  page shows it in depth.
- [Route requests](route-requests.md): what happened between the server and your action.
- [Set limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md): before you put the server in front of real
  traffic.
- [The HTTP model](../down-to-the-network/http-model.md): the messages themselves.
