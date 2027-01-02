---
description: Enrich a book of the bookshelf with data from another service using hecate.http.Client - call a JSON API, reuse pooled connections, follow or refuse redirects, bound each call with a timeout, and turn every way the other service can fail into a reason your code can act on.
order: 7
---

# Use the HTTP client

*The bookshelf wants to show what another service knows about a book. How do I call it, and what do I do when it is slow, moved or down?*

The bookshelf knows a title, an author and an ISBN. A lookup service knows more: the number of pages, the publisher, the
subjects. The bookshelf will call it and add its answer to `GET /books/{id}/details`. The call is easy to write and easy to
get wrong, because another service is outside your control: it can be slow, it can move, it can answer garbage, it can be
gone. Whatever it does, **its failure is now your failure** unless you decide otherwise. This page shows the client,
then each way the call fails and what the bookshelf does about it. The code is the project
`examples/bookshelf-traffic`.

Run the calls inside `reactor.run`. Each call *suspends* the running
[coroutine](../../reference/glossary.md#concurrency), Lua's unit of execution, while it waits on the network: the reactor
runs other coroutines meanwhile. Like the server, the client needs the native llhttp module
(`lua tools/run.lua build-native http`).

## Call a JSON API

Five lines are the whole job: create the client, get, decode, use. Against a real API only the URL changes, for example
`client:get("https://api.example.org/users/42")`. The example runs against a local server so that it can be tested.

<!-- example: packages/http/examples/hecate.http.Client.json.lua -->
```lua
-- Call a JSON API and decode the answer. The API is a local server here;
-- with a real one only the URL changes.
local reactor = require("hecate.reactor")
local json = require("hecate.json")
local http = require("hecate.http")

local function action(request)
  -- http never serialises: the action encodes the table and names its
  -- media type
  return http.Response(200, {
    content = json.encode({ id = 42, name = "Ada" }),
    fields = http.Fields({ { "Content-Type", "application/json" } }),
  })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local client <close> = http.Client()
  local response = client:get("http://127.0.0.1:" .. listener:local_address().port .. "/users/42")
  local user = response:read_json()
  print(response.status .. " " .. user.name)
  -- Prints: 200 Ada
  server:shutdown()
  reactor.join(serving)
end)
```

`response:read_json(limit?)` reads the content, bounded like `read_content`, and decodes it. Content that is not JSON
raises a `core.ProtocolError` whose `context.reason` is `invalid_json`; the message never holds the content.
`response:media_type()` returns the parsed `Content-Type`, or `nil` when it is absent or malformed: check it before you
decode if you do not trust the other side.

## What can go wrong

Between your code and the other service lies a network and a pool of connections. A call has more than one outcome.

```mermaid
flowchart TD
    C["lookup(isbn)"] --> P["client<br/>pool of connections"]
    P --> S["other service"]
    S -->|"200 + JSON"| OK["details"]
    S -->|"404"| U["unknown"]
    S -->|"301"| P
    S -->|"500"| V["unavailable"]
    S -->|"too slow"| T["timeout"]
    S -->|"garbage"| G["bad answer"]
    P -->|"no connection"| N["unreachable"]
```

The class below is the answer of the bookshelf to that diagram. It gives each outcome a name, so that the route that uses
it does not have to know anything about HTTP.

<!-- example: examples/bookshelf-traffic/src/bookshelf/enrichment.lua -->
```lua
-- Asks another service what it knows about an ISBN. The call can fail in
-- five ways, and each one becomes a reason the caller can act on.
local core = require("hecate.core")
local http = require("hecate.http")
local net = require("hecate.net")
local reactor = require("hecate.reactor")

--- What the other service knows about a book.
---@class traffic.Details
---@field pages? integer
---@field publisher? string
---@field subjects? string[]

--- Where the lookup service is, and how long a call may take.
---@class traffic.LookupSettings
---@field url string
---@field timeout number  seconds

--- The client of the ISBN lookup service.
---@class traffic.Enrichment
---@field client hecate.http.Client  shared, with its pool of connections
---@field settings traffic.LookupSettings
---@overload fun(client: hecate.http.Client, settings: traffic.LookupSettings)
---  : traffic.Enrichment
local Enrichment = core.class("Enrichment")

--- Creates the client of the service at `settings.url`; every call is bounded
--- by `settings.timeout` seconds.
---@param client hecate.http.Client
---@param settings traffic.LookupSettings
function Enrichment:init(client, settings)
  self.client = client
  self.settings = settings
end

--- Looks an ISBN up. Returns the details, or nil and a reason: `unknown` (the
--- service has no such book), `timeout` (too slow), `unavailable` (the service
--- answered with an error), `unreachable` (no connection) or `bad_answer` (a
--- reply that is not what the contract says).
---@async
---@param isbn string
---@return traffic.Details? details
---@return string? reason
function Enrichment:lookup(isbn)
  local ok, response = pcall(self.client.get, self.client, self.settings.url .. "/isbn/" .. isbn, {
    request_timeout = self.settings.timeout,
    max_content = 64 * 1024,
  })
  if not ok then
    local failure = response
    if core.is_instance_of(failure, core.DeadlineExceededError) then return nil, "timeout" end
    if core.is_instance_of(failure, reactor.TransportError)
      or core.is_instance_of(failure, net.EndOfStreamError) then
      return nil, "unreachable"
    end
    if core.is_instance_of(failure, core.ProtocolError) or core.is_instance_of(failure, http.ParseError) then
      return nil, "bad_answer"
    end
    error(failure, 0)
  end
  -- Give the connection back to the pool whatever happens next.
  local result <close> = response
  if result.status == 404 then return nil, "unknown" end
  if not result:is_successful() then return nil, "unavailable" end
  local read, details = pcall(result.read_json, result)
  if not read then
    if core.is_instance_of(details, core.DeadlineExceededError) then return nil, "timeout" end
    return nil, "bad_answer"
  end
  if type(details) ~= "table" then return nil, "bad_answer" end
  return details, nil
end

return core.finalise(Enrichment)
```

Notice the choices.

- **One client for the whole program.** `Enrichment` receives the client, it does not create it. The client owns a pool of
  connections, and the pool only helps if the same client serves every call.
- **Every call has a timeout.** `request_timeout` bounds the whole exchange, so a service that hangs cannot hold your
  request for the default five minutes.
- **A size bound.** `max_content = 64 KiB`: the answer of a lookup is small, and a hostile or broken service must not make
  you read a gigabyte.
- **Errors by class.** A deadline is `timeout`. A connection that failed is `unreachable`. A reply that breaks the protocol
  is `bad_answer`. Anything else is a bug, and is raised again.
- **The response is closed.** `local result <close> = response` gives the connection back to the pool whatever happens
  next.
- **A `404` is not an error.** A call returns when the head of the response has arrived. A `404` or a `500` is a normal
  return: you read `response.status` or call `response:is_successful()`. Only a failure of the exchange raises.

## See it work, and see it fail

The script `tour/client.lua` starts a fake lookup service on a local port, `bookshelf.fake_lookup`, whose answer depends
on the ISBN you ask. The fake is a stand-in for the real one, in the tours and the tests, and a good habit for yours.
Run the script with `hecate run tour/client.lua`.

<!-- example: examples/bookshelf-traffic/tour/client.lua -->
```lua
-- The bookshelf asks another service about an ISBN: what comes back, what
-- the pool does, and each way the call can fail. The other service is a fake
-- on a local port. Run it from the project directory:
-- `hecate run tour/client.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local Enrichment = require("bookshelf.enrichment")
local fake_lookup = require("bookshelf.fake_lookup")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local fake = fake_lookup.start()
  -- One client for the whole program: it owns the pool of connections.
  local client <close> = http.Client({ request_timeout = 10 })
  local enrichment = Enrichment(client, { url = fake.url, timeout = 0.3 })

  -- The happy path: the service knows the book.
  local found = enrichment:lookup(fake_lookup.DUNE)
  print(pretty(found))
  -- Prints: {
  --   "pages": 412,
  --   "publisher": "Chilton Books",
  --   "subjects": [
  --     "science fiction",
  --     "ecology"
  --   ]
  -- }
  print(fake.requests[#fake.requests])
  -- Prints: GET /isbn/9780441172719

  -- A second call reuses the connection of the first one.
  enrichment:lookup(fake_lookup.DUNE)
  local stats = client:pool_stats()
  print(stats.origins, stats.idle)
  -- Prints: 1	1

  -- A redirect is followed: the service moved Emma, and the client went on.
  local emma = enrichment:lookup(fake_lookup.EMMA)
  print(emma.publisher, #fake.requests)
  -- Prints: John Murray	4
  print(table.concat(fake.requests, "\n"))
  -- Prints: GET /isbn/9780441172719
  -- GET /isbn/9780441172719
  -- GET /isbn/9780141439587
  -- GET /catalogue/9780141439587

  -- The same request, told not to follow: the redirect itself comes back.
  local url = fake.url .. "/isbn/" .. fake_lookup.EMMA
  local moved = client:get(url, { redirects = false })
  print(moved.status, moved.fields:get("Location"))
  -- Prints: 301	/catalogue/9780141439587

  -- Each failure becomes a reason the caller can act on.
  local cases = {
    { "no such book", "9780000000009" },
    { "too slow", fake_lookup.SLOW },
    { "server error", fake_lookup.BROKEN },
    { "not JSON", fake_lookup.GARBLED },
    { "redirect loop", fake_lookup.LOOP },
  }
  for _, case in ipairs(cases) do
    local details, reason = enrichment:lookup(case[2])
    print(case[1], details, reason)
    -- Prints: no such book	nil	unknown
    -- too slow	nil	timeout
    -- server error	nil	unavailable
    -- not JSON	nil	bad_answer
    -- redirect loop	nil	bad_answer
  end

  -- And when nothing listens any more.
  fake.stop()
  local details, reason = enrichment:lookup(fake_lookup.DUNE)
  print("nothing listens", details, reason)
  -- Prints: nothing listens	nil	unreachable
end)
```

Read the prints in order.

**The answer.** The first print is the decoded body: pages, publisher and subjects of Dune. The second is the request the
fake saw: one `GET /isbn/…`.

**The pool.** After a second call, the pool holds one connection for one origin (`1  1`): the two calls shared a connection
instead of opening two. This is the point of keeping one client. The pool is explained below.

**The redirect.** The service moved Emma. The print shows the publisher, and the log of the fake shows why the count is
four requests: the call for Dune twice, then the address of Emma, which answered `301`, then the new one. The client
followed the redirect for you. With `redirects = false` the same request returns the `301` itself, with its `Location`.

**The failures.** Each one has a different cause and a different reaction:

- `unknown`: the service answered `404`. The book is ours but they have no record of it. This is not an error of the
  service; the details route answers `200` without the extra data.
- `timeout`: the service took more than the 0.3 seconds we allowed. The route answers `504 Gateway Timeout`.
- `unavailable`: the service answered `500`. The route answers `502 Bad Gateway`.
- `bad_answer`: the service answered `200` with a page of HTML (a maintenance page), and a redirect that points to itself was
  detected as a loop (`redirect_loop`) and refused. The route answers `502`.
- `unreachable`: nothing listens on the port any more. The same.

Why different statuses? A client of the bookshelf must be able to tell "the book does not exist" from "a service we depend
on is having a bad day, try later". The route module of the details does that mapping, with the problem classes you met in
[Answer errors with problem details](../make-it-serious/map-domain-errors-to-problem-details.md).

## Send requests

`http.Client(options?)` creates a client with its own pool. Close it with `<close>` when you are done. Methods have a
method each: `client:get(url, options?)` (also `head`, `delete`, `options`), `client:post(url, content?, options?)` (also
`put`, `patch`), and `client:request(method, url, options?)` for any other.

The URL must be absolute, `http` or `https`, and without userinfo. Anything else raises an `ArgumentError` that says why,
for example `invalid URL: userinfo in a URL is refused (RFC 9110 section 4.2.4)`. The client sends the `Host` field from the
URL and sets `Content-Length` or `Transfer-Encoding` itself.

The content of a request is a string (sent with `Content-Length`), a table (sent as JSON with
`Content-Type: application/json`), or a function `content(write)` (streamed with the chunked coding, and never
replayed).

```lua
local response = client:put(base .. "/items/7", { name = "pencil" }, {
  fields = { Authorization = "Bearer " .. token },
  request_timeout = 5,
})
```

The options of one request are `fields` (a table or a `Fields` object), `content`, `form` and `multipart` (which exclude
each other), `redirects`, `cross_origin_redirects` and `expect_continue`, `request_timeout`, `head_timeout` and
`content_timeout`, and `max_content` and `max_redirects`. Any other key raises an `ArgumentError`, which suggests the
nearest valid name when one is close. `strip_on_redirect` and the other options belong to the client (see
[`ClientOptions`](../../reference/http/ClientOptions.md)). Forms are in
[Handle forms and multipart](handle-forms-and-multipart.md).

## Read the response, and give the connection back

A call returns when the [head](../../reference/glossary.md#http) of the response has arrived: its status line and its
fields. The content is read lazily. `response:read_content(limit?)` returns the whole content (there is no default bound, and the whole content is held in memory: set `max_content` on the client or on a request to bound it;
over it, `http.ContentError` with `context.reason = "too_large"`).
`response:stream_content()` returns a `ContentStream` and nothing is buffered beyond one read: use it for a big answer, as
[Stream HTTP content](stream-http-content.md) shows.

A response whose content is not read holds its connection, and its slot in the pool: a
[lease](../../reference/glossary.md#http), the right to use one connection for one exchange. It holds the lease until the
content is read to its end, or until `response:close()` is called, which drops the connection. Declare the response with
`<close>` when you stream it, as `Enrichment` does. Responses to HEAD, 204, 304 and zero-length content give their
connection back at once.

## The pool

The client keeps connections per [origin](../../reference/glossary.md#http): the scheme, host and port of a URL. Opening a
connection costs a round trip (and a handshake for HTTPS), so reusing one is much faster. HTTP/1.1 calls this a
[persistent connection](../../reference/glossary.md#http).

- `max_connections_per_origin`, 8: connections to one origin, in use or idle. The next request waits.
- `max_idle_connections`, 64: idle connections in all.
- `idle_timeout`, 30 s: the lifetime of an idle connection. It is shorter than the 75 seconds of the server, so the client
  closes first.

A reused connection may turn out dead before any byte of the response arrived. The request is then retried once, on a
new connection. This applies only to idempotent methods with replayable content: a `POST` is never repeated.
`client:pool_stats()` reports `idle` and `origins`, as the script did. `client:close()` closes the idle connections and
refuses further requests: a request on a closed client raises `core.StateError`.

## Redirects

The client follows 301, 302, 303, 307 and 308 when they carry a `Location`, up to 10 times (`max_redirects`). Pass
`redirects = false` to receive the redirect response itself.

- 301 and 302 turn a `POST` into a `GET`. 303 turns anything but `GET` and `HEAD` into a `GET`.
- `Authorization`, `Cookie`, `Proxy-Authorization`, `X-Api-Key` and `X-Auth-Token` are removed when the origin changes, so
  a redirect cannot carry your credentials to someone else. Add more names with `strip_on_redirect`.
- A 307 or 308 that would send the content to another origin is not followed: the response is returned. Set
  `cross_origin_redirects = true` to follow it.
- A redirect from https to http is refused, unless you set `allow_downgrade = true`.

A redirect that fails raises a `ProtocolError`, and its `context.reason` says why: `redirect_loop`, `too_many_redirects`,
`downgrade` or `bad_location`. The loop of the script was a `redirect_loop`.

## Timeouts

A [timeout](../../reference/glossary.md#concurrency), a relative duration in seconds, bounds one part of the exchange.

- `connect_timeout`, 30 s: the connect and the TLS handshake.
- `head_timeout`, 30 s: from the end of the request to the end of the response head.
- `content_timeout`, 60 s: the wait between two reads of content.
- `write_timeout`, 60 s: one write to the server.
- `request_timeout`, 300 s: the whole request, redirects and content included.

A response content that stalls longer than `content_timeout` raises `http.ContentError` with `context.reason = "timeout"`.
The other timeouts raise `core.DeadlineExceededError`, `request_timeout` included when it expires during the content.
`request_timeout` can be set for one request, as `Enrichment` does; a streaming download that legitimately lasts longer
than five minutes needs a larger value. A request that is cancelled or fails drops its connection.

## Handle failures

Errors are core error objects. These are the ones you will catch:

- `reactor.TransportError`: the connection failed. Its message and `context.attempts` may list the addresses a name
  resolved to. Do not forward them to a [peer](../../reference/glossary.md#concurrency).
- `core.DeadlineExceededError`: a timeout expired (all but `content_timeout`).
- `net.EndOfStreamError`: the server closed before or inside the response.
- `net.TlsError`: the TLS handshake or verification failed.
- `http.ParseError`: the response is malformed, or over a `parser` limit.
- `http.ContentError`: the content is over `max_content` (`too_large`), or stalled longer than `content_timeout`
  (`timeout`).
- `core.ProtocolError`: a redirect problem, or a refused response (101 and upgrades are refused).

The `ContentError` of the client carries no `context.status`: a status is the server's to give. If it escapes an action,
the server answers it with a `500`, which is why `Enrichment` catches what it can and turns it into a reason.

> [!WARNING] The client does not filter addresses by default
> A program that fetches URLs chosen by someone else (webhooks, link previews) must refuse private, loopback and
> link-local addresses, and a redirect can lead there. Pass `check_address` (below) to do it.

## Refuse internal addresses

A service that fetches a URL chosen by its users can be tricked into calling your own network (SSRF): a name that resolves
to `127.0.0.1`, a cloud metadata address, or a redirect to one. Give the client `check_address`, a function called with
each resolved IP address before the client connects to that very address. Return `true` to allow it; anything else drops the address; when none
is left the request fails with a `TransportError` whose `context.reason` is `check_address`.

```lua
local client = http.Client({
  -- Your policy: loopback, private, link-local.
  check_address = function(ip) return not is_internal(ip) end,
})
```

The check runs on every new connection, redirects included, and the connection is made to the address that was checked,
so a name that changes its answer afterwards gains nothing. A pooled connection is reused without a new call. Hecate
does not ship a list of internal ranges: the policy is yours. Remember the IPv4-mapped IPv6 forms such as
`::ffff:127.0.0.1`, and `0.0.0.0` and `::`, which reach the local machine on several systems. Only `true` allows an address; any other value refuses it, and an error it raises fails the request.

## HTTPS, and what does not exist yet

For https, the client trusts the system store, and it cannot be told to skip verification. The client options of TLS are in
[Set limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md). Not available: HTTP proxies, compression, a
cookie jar, HTTP/2, `Retry-After` and retries of your own. Only a request on a pooled connection that died is repeated once.

## Going further

- [Use the container](use-the-container.md): the next question. `Enrichment` needs a client, a URL and a timeout: who
  builds them, once, and closes the pool when the application stops?
- [Deadlines and cancellation](../concurrency-and-processes/deadlines-and-cancellation.md): bound a whole request that
  makes several calls, not one.
- [Stream HTTP content](stream-http-content.md): read a big answer chunk by chunk.
- [Handle forms and multipart](handle-forms-and-multipart.md): send a form or a file to another service.
- [Set limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md): the same timeouts, on the server side, and
  TLS options.
- [Test an application](../start/test-an-application.md): replace the service with a fake in a test.
