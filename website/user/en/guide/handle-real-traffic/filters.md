---
description: Protect the bookshelf's writing routes with an authentication filter and let a browser call it from another site with a CORS filter - what a filter is, the four layers and their order, what each layer can see, and what is not available yet.
order: 3
---

# Filters

*How do I run code around my actions, to check who is calling or to let a browser call from another site, without repeating it in every action?*

The bookshelf now accepts books from anyone. Two needs appear at once. Only known users may add or change data, and a
web page served from `https://shelf.example` must be allowed to call the API. Both are about *the request*, not about
books. Writing the check in every action would repeat it, and forgetting it once would be a hole. A
[filter](../../reference/glossary.md#object-model-and-architecture) is the place for such code: it wraps the
[action](../../reference/glossary.md#object-model-and-architecture) of a route. The code is the project
`examples/bookshelf-traffic`.

## A chain around the action

The filters of a request form a
[chain of responsibility](../../reference/glossary.md#object-model-and-architecture): an ordered list of handlers,
each of which sees the request on the way in and the result on the way out, and may stop the request before the next
one.

```mermaid
flowchart TD
    Q["request"] --> F1["filter 1<br/>authenticate"]
    F1 -->|"passes"| F2["filter 2<br/>another"]
    F2 -->|"passes"| A["action"]
    F1 -->|"refuses: 401"| R["response"]
    A --> F2
    F2 --> F1
    F1 --> R
```

A filter that refuses answers by itself, and the action never runs. A filter that passes the request on gets the
result back and may change it. Think of the layers of an onion: the request goes in through all of them, the response
comes out through all of them in reverse.

## Write a filter

A filter is any table with a `handle(self, request, next)` function: a plain table or an instance of a class.

```lua
local pass_through = {
  handle = function(self, request, next)
    local result = next(request)  -- the rest of the chain, then the action
    return result
  end,
}
```

In `handle` a filter can do three things.

- **Pass** the request on with `return next(request)`, possibly after changing the request.
- **Short-circuit**: return a result without calling `next`, so the action never runs.
- **Post-process**: change what `next` returned before returning it.

An error raised by a filter is handled like an error of the action: it becomes
[problem details](../make-it-serious/map-domain-errors-to-problem-details.md). The chain is composed once, at boot, so a
filter costs no allocation per request. Nothing stops a filter from calling `next` twice; do it only on purpose.

## Authenticate with a filter

Authentication answers *who is calling?* The bookshelf uses a bearer token: the client writes
`Authorization: Bearer <token>`, and the filter looks the token up. A request without a known token is refused with
`401 Unauthorized`, and RFC 9110 asks the answer to say how to authenticate, in a `WWW-Authenticate` field. Here are the
two filters of the project.

<!-- example: examples/bookshelf-traffic/src/bookshelf/filters.lua -->
```lua
-- Two filters of the bookshelf: authentication, which refuses a request
-- before its action runs, and CORS, which answers the preflight request of
-- a browser and marks the responses to an allowed origin.
local schema = require("hecate.schema")
local hecate = require("hecate")
local http = require("hecate.http")

local filters = {}

---@class traffic.Request : hecate.kernel.Request
---@field principal string?  the user the authentication filter recognised

--- The filter that lets through the requests with a known bearer token and
--- sets `request.principal`; it answers any other with a 401 and the
--- `WWW-Authenticate` field that RFC 9110 asks for.
---@param tokens table<string, string>  bearer token to user name
---@return hecate.kernel.Filter
function filters.authenticate(tokens)
  return {
    handle = function(_, request, next)
      local token = (request.fields:get("Authorization") or ""):match("^Bearer (%S+)$")
      local user = token and tokens[token]
      if user == nil then
        local refused = http.problem.response(401, "A bearer token is needed.")
        refused.fields:set("WWW-Authenticate", 'Bearer realm="bookshelf"')
        return refused
      end
      request.principal = user
      return next(request)
    end,
  }
end

--- The filter that answers CORS for one origin. It is global, because the
--- preflight `OPTIONS` request of a browser matches no declared route and
--- only the global filters see it.
---@param allowed_origin string  `https://shelf.example`
---@return hecate.kernel.Filter
function filters.cors(allowed_origin)
  return {
    handle = function(_, request, next)
      local origin = request.fields:get("Origin")
      if origin ~= allowed_origin then return next(request) end
      local response
      if request.method == "OPTIONS" and request.fields:get("Access-Control-Request-Method") then
        response = http.Response(204)
        response.fields:set("Access-Control-Allow-Methods", "GET, POST, PUT")
        response.fields:set("Access-Control-Allow-Headers", "Authorization, Content-Type")
        response.fields:set("Access-Control-Max-Age", "600")
      else
        -- A global filter receives a Response: the result is serialised.
        response = next(request)
      end
      response.fields:set("Access-Control-Allow-Origin", origin)
      response.fields:add("Vary", "Origin")
      return response
    end,
  }
end

--- The route module of `GET /me`: who the authentication filter saw.
---@param protect hecate.kernel.Filter
---@return hecate.kernel.RouteModule
function filters.me_routes(protect)
  local routes = hecate.routes("me", { filters = { protect } })
  routes:get("/me", {
    name = "me.show",
    summary = "Shows the authenticated user",
    responses = {
      [200] = schema.object({ user = schema.string() }),
      [401] = hecate.problem.Unauthorized,
    },
    ---@param request traffic.Request
    action = function(request) return { user = request.principal } end,
  })
  return routes
end

return filters
```

The authentication filter is a function that returns a filter, so that the table of tokens is given once, at boot. It
short-circuits with a `401`, or it stores the user on the request (`request.principal`, a plain field of your own,
declared by the class `traffic.Request` for the type checker) and passes on. The routes that write list it:
`filters = { protect }` in the route declaration, as you saw in the authors module of
[Route requests](route-requests.md). The routes that only read declare none, so `GET /authors` stays open.

The script `tour/filters.lua` shows what a client reads. Run it with `hecate run tour/filters.lua`.

<!-- example: examples/bookshelf-traffic/tour/filters.lua -->
```lua
-- Filters around the actions of the bookshelf: authentication and CORS.
-- Run it from the project directory: `hecate run tour/filters.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local client = test.boot(bookshelf.options())
  local herbert = { json = { name = "Frank Herbert" } }

  -- No token: the filter answers before the action, and before the content
  -- of the request is read.
  local anonymous = client:post("/authors", herbert)
  print(anonymous.status, anonymous.fields:get("WWW-Authenticate"))
  -- Prints: 401	Bearer realm="bookshelf"
  local listing = client:get("/authors")
  print(listing.status, #listing:read_json())
  -- Prints: 200	0

  -- A wrong token is refused the same way.
  local wrong = client:post("/authors", {
    json = herbert.json, fields = { Authorization = "Bearer guess" },
  })
  print(wrong.status, pretty(wrong:read_json()))
  -- Prints: 401	{
  --   "detail": "A bearer token is needed.",
  --   "status": 401,
  --   "title": "Unauthorized",
  --   "type": "about:blank"
  -- }

  -- A known token reaches the action, and the filter says who it saw.
  local bearer = { Authorization = "Bearer s3cret" }
  local created = client:post("/authors", { json = herbert.json, fields = bearer })
  print(created.status, created:read_json().name)
  -- Prints: 201	Frank Herbert
  local me = client:get("/me", { fields = bearer })
  print(me.status, me:read_json().user)
  -- Prints: 200	ada

  -- CORS. A browser asks first, with a preflight request that matches no
  -- declared route (OPTIONS is answered by the router): only a global filter
  -- can answer it.
  local origin = "https://shelf.example"
  local preflight = client:options("/books", {
    fields = { Origin = origin, ["Access-Control-Request-Method"] = "POST" },
  })
  print(preflight.status, preflight.fields:get("Access-Control-Allow-Methods"))
  -- Prints: 204	GET, POST, PUT
  print(preflight.fields:get("Access-Control-Allow-Origin"))
  -- Prints: https://shelf.example

  -- The real request carries the permission in its answer, even a 401.
  local refused = client:post("/books", { json = {}, fields = { Origin = origin } })
  print(refused.status, refused.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 401	https://shelf.example
  local stranger = client:get("/books", { fields = { Origin = "https://evil.example" } })
  print(stranger.status, stranger.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	nil
end)
```

The first print is the refusal: `401` and the `WWW-Authenticate` field. Notice that the second request, a read, passes
without a token. Then a wrong token gets the same problem details as no token: the answer does not say which one it was.
A known token reaches the action, and `GET /me` shows that the filter told the action who it saw: `ada`.

One more thing, easy to miss. The filter ran *before the kernel read the body of the request*. Validation of the inputs
happens after the last filter, just before the action, so a request refused by a filter costs no read of its content.

> [!WARNING] The table lookup is an illustration
> `tokens[token]` compares texts in a way that can leak, by timing, how many leading characters were right. In a real
> application, use the [bearer authentication of `hecate.security`](use-bearer-tokens.md) with a real verifier, or keep
> only hashes of tokens and compare in constant time.

To refuse with a body only, with no field to add, a filter can also return a problem such as
`hecate.problem.Forbidden { detail = "..." }`: the serialisation after the chain answers it.

## Answer CORS with a filter

A browser runs a page from one **origin** (scheme, host and port), and by default it forbids that page to read the answer
of a server at another origin. This is the *same-origin policy*, and it protects users. **CORS** (cross-origin resource
sharing) is how a server says "this other origin may". The page at `https://shelf.example` calls the API at another
address, so the API must say yes.

For a request that could change data (a `PUT`, or a `POST` with JSON), the browser first sends a **preflight**: an
`OPTIONS` request that asks permission, with the fields `Origin` and `Access-Control-Request-Method`. Only if the answer
allows it does the browser send the real request.

```mermaid
sequenceDiagram
    participant B as Browser
    participant A as API
    B->>A: OPTIONS /books (Origin, Request-Method POST)
    A-->>B: 204 Allow-Origin, Allow-Methods
    B->>A: POST /books (Origin, Authorization)
    A-->>B: 201 Allow-Origin
```

The CORS filter of the project is *global*, for two reasons, and the second half of the script shows both. The preflight
matches no declared route (the router answers `OPTIONS` itself), and only the global filters see it. And a global filter
receives a `Response`, so it can set `Access-Control-Allow-Origin` on every answer, including a `401` from an inner
filter: without it the browser would hide the refusal from the page. It adds `Vary: Origin` so that a cache keeps one
answer per origin.

In the prints: the preflight is a `204` that lists the allowed methods and echoes the origin. The refused `POST` still
carries `Access-Control-Allow-Origin`. And a request from `https://evil.example` gets no such field (`nil`): the server
answered, but the browser will not give the answer to that page. Note that CORS is a rule that browsers enforce; it
never stops a `curl`. It is no substitute for authentication.

### Use the shipped CORS filter

When the policy is a list of origins, you need not write the filter. `hecate.kernel` ships one, driven by keys, so that a
container can set it from its environment. It is off until you enable it and allows no origin by default.

```text
HECATE_CORS__ENABLED=true
HECATE_CORS__ALLOWED_ORIGINS=https://app.example.com,https://admin.example.com
HECATE_CORS__ALLOWED_HEADERS=Authorization,Content-Type
HECATE_CORS__ALLOW_CREDENTIALS=true
```

The same keys go in `config/default.lua` (under `cors`) or in the `cors` option of `Application`, which wins key by key.
The filter is the outermost global filter. It answers a preflight itself, with `204`, and adds
`Access-Control-Allow-Origin` to the responses of an allowed origin. By default only `GET`, `HEAD` and `POST` are allowed
and `max_age` is 600: list `allowed_methods` when you need `PUT` or `DELETE`, or their preflight is refused silently.
Origins are compared exactly, as the browser writes them (`scheme://host[:port]`, lower case). A preflight that asks for
a method or a header field you did not allow gets no permission, so the browser blocks the call. `*` is accepted alone,
and never together with credentials: boot fails with an `ArgumentError` that names the key. The configuration
specification lists every key and default under "The CORS keys".

## Four layers, and their order

A filter can be attached at four places. The order is global, module, controller, then route, outermost first. Inside a
list, the first filter is the outermost.

- **Global**: the `filters` option of `Application`. It applies to every request, including those that match no route.
- **Feature module**: the `filters` field of the module table. It applies to the routes of that module.
- **Controller**: the class field `filters`. It applies to the routes of that controller.
- **Route**: the `filters` field of the declaration. It applies to that route.

The example traces one filter of each layer. Notice the order printed on the way in, and the reverse on the way out.

<!-- example: packages/hecate/examples/hecate.Application.filters.lua -->
```lua
-- The order of the filter chain: the filters of the application, of the
-- feature module, of the controller, then of the route, outermost first.
-- Each filter sees the request on the way in and the result on the way out.
local core = require("hecate.core")
local http = require("hecate.http")
local hecate = require("hecate")

-- A filter is any table with a `handle(self, request, next)` function.
local trail = {}
local function trace(name)
  return {
    handle = function(_, request, next)
      trail[#trail + 1] = name
      local result = next(request)
      trail[#trail + 1] = "/" .. name
      return result
    end,
  }
end

local Reports = core.class("Reports", hecate.Controller)
Reports.prefix = "/reports"
Reports.filters = { trace("controller") }
hecate.Controller.route(Reports, {
  method = "GET", path = "/daily", name = "report.daily", action = "daily",
  filters = { trace("route") },
})
function Reports:daily()
  trail[#trail + 1] = "action"
  return { total = 42 }
end
core.finalise(Reports)

local app = hecate.Application({
  filters = { trace("global") },
  modules = {
    { name = "reporting", routes = { Reports }, filters = { trace("module") } },
  },
})
local serve = app:boot()

local function get(target)
  trail = {}
  local request = http.Request({
    method = "GET", target = target, fields = http.Fields(),
  })
  return serve(request).status
end

print(get("/reports/daily"))
-- Prints: 200
print(table.concat(trail, " ", 1, 5))
-- Prints: global module controller route action
print(table.concat(trail, " ", 6))
-- Prints: /route /controller /module /global

-- Only the global filters see a request that matches no route.
print(get("/nothing"))
-- Prints: 404
print(table.concat(trail, " "))
-- Prints: global /global
```

A route module has no layer of its own. The option `filters` of `hecate.routes(name, { filters = ... })` gives the
*default* filters of its routes: a route that declares `filters` replaces them, and `filters = {}` removes them. The
filters of a controller, by contrast, always run, before those of the route.

## What each layer sees

The global filters wrap the routing step. They see every request: the `404`, `405` and `400` problem responses and the
automatic answer to `OPTIONS` pass through them. When they run, the route is not known yet: `request.parameters.path` is
empty and `request.services` is not set.

The other layers run after routing. There:

- `request.services` is the [service scope](../../reference/glossary.md#object-model-and-architecture) of the request,
  when the application has a container ([Use the container](use-the-container.md));
- `request.parameters.path` holds the path parameters as raw strings;
- the inputs are not validated yet. The kernel coerces and validates the path, query, header fields, cookies and content
  after the last filter, just before the action.

What `next` returns differs too. For a **global** filter, `next` returns a `hecate.http.Response`: the result is already
serialised, and an error is already a problem response. For a **module, controller or route** filter, `next` returns
what the action returned: a value, a `Response` or a problem. The serialisation happens after the chain. A filter that
sets response header fields is therefore a global filter, or it must handle each kind of result.

A response whose content is a function (a stream) is written after the chain has returned. A filter can set its fields,
not read or change its content.

## What does not exist yet

- **Compression.** hecate has no compression codec. A filter could replace the content of a response with a compressed
  one, but the codec would be a third-party dependency, which needs an architecture decision first.
- **Request identifiers.** Binding a request id in the [ambient context](../../reference/glossary.md#concurrency), so that
  every log record of a request carries it, is designed (ADR 0025) and deferred. A global filter can read or create an
  `X-Request-Id` field and set it on the response, and `log.bind({ request_id = id }, next, request)` binds it for the
  records written while the rest of the chain runs (see
  [Log structured records](../make-it-serious/log-structured-records.md)).
- **Built-in filters.** No access log, rate limiting or authentication filter ships with the kernel. The access log is
  the `on_response` hook of the server (see `examples/hello`).

## Going further

- [Encode and decode JSON](encode-and-decode-json.md): the next question. What do the numbers, nulls and lists of the
  bookshelf look like on the wire, and what can go wrong?
- [Use the container](use-the-container.md): how a filter or an action gets its services from `request.services`.
- [Serve HTTP](serve-http.md): back to the layer under the kernel, which a global filter sits just above.
- [Map domain errors to problem details](../make-it-serious/map-domain-errors-to-problem-details.md): the `401` above is
  one more problem; the page shows how to declare your own.
- [Log structured records](../make-it-serious/log-structured-records.md): log who called, with bound fields.
