---
description: Let hecate.container build and wire the services of the bookshelf - the lookup client, its HTTP client, a per-request audit - choose how long each instance lives, have mistakes found at boot instead of in production, close services in order, and replace one with a fake in a test.
order: 8
---

# Use the container

*My services need each other: the lookup service needs an HTTP client, a request needs an audit. Who builds them, how long does each live, and what happens if I wire them wrongly?*

The previous page wrote `Enrichment`, which needs a client, a URL and a timeout. Somebody has to create the client once,
give it to `Enrichment`, and close its pool when the application stops. In a small program you do it by hand in `main.lua`.
As the application grows, the order of creation, the lifetime of each object and the cleanup become a puzzle that you solve
again each time a service is added. A **container** solves it once. The code is the project
`examples/bookshelf-traffic`.

## The idea: say what you need, do not build it

When one object needs another, it can build it itself, look it up in a global place, or **receive it** from whoever
creates it. The third way is called dependency injection, and it is the one hecate uses: a service lists what it needs in
its constructor and never asks for anything else. There is no global container, and no way for a service to reach one.

The [container](../../reference/glossary.md#object-model-and-architecture) is the object that does the creating. You tell
it, in one place, which [services](../../reference/glossary.md#object-model-and-architecture) exist, what each one needs
and how long one instance should live. That place is the
[composition root](../../reference/glossary.md#object-model-and-architecture). The container then checks the whole graph
before anything runs, and builds each service when it is first asked for.

```mermaid
flowchart TD
    E["enrichment"] --> H["http_client"]
    E --> L["lookup_settings"]
    A["audit"] --> K["clock"]
    A --> T["audit_trail"]
    R["details route"] --> E
    R --> A
```

`hecate.container` depends only on `hecate.core`, needs no native module, and never suspends. The kernel uses it: you pass
a function `services` to the `Application`, and the kernel binds, validates, opens one scope per request and closes
everything at the end.

## Bind the services

A container is used in three steps: **bind** the services, **validate** the graph once, then **resolve** services. This is
the composition root of the bookshelf.

<!-- example: examples/bookshelf-traffic/src/bookshelf/services.lua -->
```lua
-- The composition root of the services: what each one needs, and how long
-- one instance lives. The container checks the whole graph at boot.
local core = require("hecate.core")
local http = require("hecate.http")
local container = require("hecate.container")
local Enrichment = require("bookshelf.enrichment")

local services = {}

--- The clock of the application: the one place that knows what time it is.
---@class traffic.Clock
---@overload fun(): traffic.Clock
local Clock = core.class("Clock")
function Clock:now() return os.time() end
services.Clock = core.finalise(Clock)

--- What one request did, written down while it runs and kept when it ends.
---@class traffic.Audit
---@field notes string[]
---@field clock traffic.Clock
---@field trail table[]
---@overload fun(clock: traffic.Clock, trail: table[]): traffic.Audit
local Audit = core.class("Audit")

---@param clock traffic.Clock
---@param trail table[]  shared by every request: where finished audits go
function Audit:init(clock, trail)
  self.clock, self.trail, self.notes = clock, trail, {}
end

--- Writes down one thing the request did.
---@param text string
function Audit:note(text) self.notes[#self.notes + 1] = text end

--- Called by the container when the request ends: the audit joins the trail.
function Audit:__close()
  self.trail[#self.trail + 1] = { at = self.clock:now(), notes = self.notes }
end
services.Audit = core.finalise(Audit)

--- What the services are built from.
---@class traffic.ServiceOptions
---@field shelf traffic.Store  the catalogue
---@field lookup_url string  where the lookup service is
---@field lookup_timeout number  seconds one lookup may take

--- Binds the services of the bookshelf.
---@param binder hecate.container.Container
---@param options traffic.ServiceOptions
function services.bind(binder, options)
  binder:bind("clock", Clock, { lifetime = container.Lifetime.singleton })
  binder:bind("shelf", function() return options.shelf end, { lifetime = "singleton" })
  binder:bind("audit_trail", function() return {} end, { lifetime = "singleton" })
  binder:bind("lookup_settings", function()
    return { url = options.lookup_url, timeout = options.lookup_timeout }
  end, { lifetime = "singleton" })
  binder:bind("http_client", function() return http.Client({ request_timeout = 10 }) end,
    { lifetime = "singleton" })
  binder:bind("enrichment", Enrichment, {
    lifetime = "singleton",
    requires = { "http_client", "lookup_settings" },
  })
  binder:bind("audit", Audit, { lifetime = "scoped", requires = { "clock", "audit_trail" } })
end

return services
```

`bind(key, definition, options?)` registers one service, and returns the container so that calls chain.

- The **key** is a non-empty string, or an [interface](../../reference/glossary.md#object-model-and-architecture) made by
  `core.interface`. A key has one binding: binding it twice raises `DuplicateBindingError`. `has(key)` tells whether a key
  is bound, without building anything.
- The **definition** is a finalised class, called as `Class(dependency1, dependency2, ...)`, or a function (a factory),
  called with the same arguments. `http_client` and `lookup_settings` are factories.
- `requires` lists the keys of the dependencies, in the order of the constructor arguments. Dependencies are declared,
  never guessed from parameter names. `enrichment` requires `http_client` and `lookup_settings`, and receives them as
  `Enrichment(client, settings)`.
- `lifetime` is required: `"singleton"`, `"scoped"` or `"transient"` (or a member of `container.Lifetime`). Binding without
  it raises `ArgumentError`, so what a service shares is always written where it is bound.

A definition must run to completion without suspending. While one suspends, resolving the same key from another
computation raises `ContainerError`.

## Choose a lifetime

How long should one instance live? That is a question about sharing, and the answer differs per service.

- **`singleton`**: one instance for the whole container. It is created at the first resolution, then shared. The HTTP
  client is one: its pool is the point. So is the clock, and the shelf.
- **`scoped`**: one instance per [service scope](../../reference/glossary.md#object-model-and-architecture), created at
  the first resolution in that scope and shared inside it. `audit` is scoped: everything one request does is written in
  the same audit, and the next request starts a new one.
- **`transient`**: a new instance at every resolution, never cached. It is closed by its scope if it defines `__close`.

A service scope is the region in which a scoped service has one instance. `container:open_scope()` makes one, and the
kernel opens one for each request, as `request.services`, and closes it when the request ends. It is not a reactor scope:
it is an ordinary value, and every computation that receives it sees the same scoped instances. A scoped service is
shared across `fork`, not copied.

```mermaid
flowchart TD
    C["container<br/>singletons: clock, http_client, enrichment"] --> Q1["request 1<br/>scope: its own audit"]
    C --> Q2["request 2<br/>scope: its own audit"]
```

The route of the details resolves what it needs from the scope of its request.

<!-- example: examples/bookshelf-traffic/src/bookshelf/details.lua -->
```lua
-- The route module of `GET /books/{id}/details`: a book with what another
-- service knows about its ISBN. Its services come from the container of the
-- request.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local details = {}

--- The route module of the details.
---@return hecate.kernel.RouteModule
function details.routes()
  local routes = hecate.routes("details")

  routes:get("/books/{id}/details", {
    name = "books.details",
    summary = "Shows a book with the details another service knows",
    parameters = { path = { id = schemas.BookId } },
    responses = {
      [200] = schemas.BookDetails,
      [404] = hecate.problem.NotFound,
      [502] = hecate.problem.BadGateway,
      [504] = hecate.problem.GatewayTimeout,
    },
    action = function(request)
      local id = assert(request.parameters.path).id
      local shelf = request.services:resolve("shelf")
      local book = shelf.books[id]
      if book == nil then return catalogue.find_book(shelf, id) end
      request.services:resolve("audit"):note(("details of book %d"):format(id))
      local found, reason = request.services:resolve("enrichment"):lookup(book.isbn)
      if found == nil and reason == "timeout" then
        return hecate.problem.GatewayTimeout({ detail = "The lookup service is too slow." })
      elseif found == nil and reason ~= "unknown" then
        return hecate.problem.BadGateway({ detail = "The lookup service failed: " .. reason .. "." })
      end
      found = found or {}
      return {
        book = book,
        pages = found.pages,
        publisher = found.publisher,
        subjects = found.subjects or {},
      }
    end,
  })

  return routes
end

return details
```

Notice that the route never builds anything. `request.services:resolve("enrichment")` returns the shared one, and
`resolve("audit")` the one of this request. Only the composition root and the kernel call `resolve`. A controller can ask
for its services without even that: a `dependencies` table maps a field name to a binding name, and the kernel fills the
fields of a new controller instance for each request.

Resolution rules: `scope:resolve(key)` builds any service. `container:resolve(key)` builds singletons, and transients whose
dependencies are all singletons or transients, because it has no service scope. A service that needs a scoped one, or a
closable transient that no singleton owns, raises `LifetimeError` there, before anything is constructed.

## See the lifetimes, a fake and a mistake

The script `tour/container.lua` boots the bookshelf with two fakes in place of real services, then checks lifetimes and
makes a composition fail. Run it with `hecate run tour/container.lua`.

<!-- example: examples/bookshelf-traffic/tour/container.lua -->
```lua
-- The services of the bookshelf: lifetimes, injection, a fake in a test, and
-- the mistakes the container finds at boot. Run it from the project
-- directory: `hecate run tour/container.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local container = require("hecate.container")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- Two fakes: a clock that always says the same time, and a lookup service
-- that knows one book. They stand in for the real services in a test.
local fixed_clock = { now = function() return 1700000000 end }
local fake_enrichment = {
  lookup = function(_, isbn)
    if isbn == "9780441172719" then return { pages = 412, subjects = { "ecology" } } end
    return nil, "unknown"
  end,
}

reactor.run(function()
  local client, application = test.boot(bookshelf.options(), {
    { key = "clock", value = fixed_clock },
    { key = "enrichment", value = fake_enrichment },
  })
  local services = assert(application.container)
  local bearer = { Authorization = "Bearer s3cret" }
  client:post("/authors", { json = { name = "Frank Herbert" }, fields = bearer })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    fields = bearer,
  })

  -- A singleton is one object for the whole application.
  print(services:resolve("enrichment") == services:resolve("enrichment"))
  -- Prints: true

  -- The action of `GET /books/{id}/details` resolves what it needs from the
  -- scope of its request, here with the fakes.
  local details = client:get("/books/1/details")
  print(details.status, pretty(details:read_json()))
  -- Prints: 200	{
  --   "book": {
  --     "author_id": 1,
  --     "id": 1,
  --     "isbn": "9780441172719",
  --     "title": "Dune"
  --   },
  --   "pages": 412,
  --   "subjects": [
  --     "ecology"
  --   ]
  -- }

  -- A request that never asks for the audit creates none: it is built on
  -- first use.
  client:get("/books/9/details")

  -- The request left one audit when its scope closed, at the time of the
  -- fake clock.
  for _, audit in ipairs(services:resolve("audit_trail")) do
    print(audit.at, json.encode(audit.notes))
    -- Prints: 1700000000	["details of book 1"]
  end

  -- A scoped service is one object per service scope. The kernel opens one
  -- scope for each request and closes it when the request ends.
  do
    local request <close> = services:open_scope()
    local other <close> = services:open_scope()
    print(request:resolve("audit") == request:resolve("audit"))
    -- Prints: true
    print(request:resolve("audit") == other:resolve("audit"))
    -- Prints: false
  end
end)

-- The container finds the mistakes of a composition at boot, all at once.
local broken = container.Container()
local function service() return {} end
broken:bind("exporter", service, { lifetime = "singleton", requires = { "report" } })
broken:bind("report", service, { lifetime = "singleton", requires = { "exporter" } })
broken:bind("cache", service, { lifetime = "singleton", requires = { "audit" } })
broken:bind("audit", service, { lifetime = "scoped" })
broken:bind("mailer", service, { lifetime = "singleton", requires = { "smtp" } })
local ok, graph = pcall(function() broken:validate() end)
---@cast graph hecate.container.GraphError
print(ok, #graph.context.problems)
-- Prints: false	3
for _, problem in ipairs(graph.context.problems) do
  print(problem.code, problem.context.path and table.concat(problem.context.path, " -> "))
  -- Prints: hecate.container.CycleError	exporter -> report -> exporter
  -- hecate.container.LifetimeError	cache -> audit
  -- hecate.container.MissingBindingError	mailer -> smtp
end
```

**Overrides.** `test.boot(options, overrides)` takes a list of replacements. The script replaces the clock by an object
that always says the same time, and `enrichment` by an object that knows one book. No network is involved: the request
`GET /books/1/details` returned the book with pages and subjects from the fake. The route was not changed, and did not
know. That is the payoff of constructor injection.

**Singleton.** The first print is `true`: two resolutions of `enrichment` give the same object.

**Scoped, lazily.** The second request, for a book that does not exist, never asked for the audit, so none was built. The
audit of the first request was written when its scope closed: one record, at the time of the fake clock, with the
note that the route added. Then, with scopes opened by hand, the same audit within a scope (`true`) and another one in
another scope (`false`).

**Mistakes at boot.** The last lines compose a graph wrongly in three ways, and `validate` reports every problem at once, in
the order of binding, not only the first: a cycle (`exporter` needs `report`, which needs `exporter`), a singleton `cache`
that depends on the scoped `audit` (it would keep an object of one request alive for the whole process), and a missing
binding (`mailer` needs `smtp`, which nobody bound). The path is printed so that you can find the wire to cut.

Why validate at boot? A wrong graph is a mistake of the *code*, not of the data. Finding it when the application starts is
a failed deploy that nobody sees. Finding it on the first request that needs the service is an incident.

## Validate at boot

`container:validate()` checks every binding without constructing anything. It reports:

- a **missing binding**: a required key that is not bound (`MissingBindingError`);
- a **cycle**: `a -> b -> c -> a`, the shortest case being a binding that requires itself (`CycleError`);
- a **lifetime violation**: a singleton that depends on a scoped service, directly or through transients
  (`LifetimeError`);
- a class that does not implement its **interface** key (`core.ConformanceError`).

There is no lazy resolution to break a cycle: restructure the services instead, for example by giving the shared part its
own service that both need.

`validate` collects every problem and raises one `GraphError`; `err.context.problems` lists them. A validated graph raises
none of these at request time: what can still fail is the code of a constructor. Validation also freezes the container:
afterwards `bind` and `override` raise `core.StateError`, and before it has succeeded `resolve` and `open_scope` do too.

`validate` returns the container and a list of **warnings**, which never fail it. A singleton that directly depends on a
transient gets a warning with `code = "singleton_over_transient"`, because that transient is built once and lives as long
as the process. The container has no logger; the kernel reports the warnings.

This is a small example of all three lifetimes, with a transient:

<!-- example: packages/container/examples/hecate.container.Container.lua -->
```lua
-- Bind services, validate the graph at boot, then resolve them: a singleton
-- is shared, a scoped service lives in one service scope (one per request), a
-- transient is built for each caller.
local core = require("hecate.core")
local container = require("hecate.container")

local Clock = core.class("Clock")
function Clock:now() return 1700000000 end
core.finalise(Clock)

local Session = core.class("Session")
function Session:init(clock) self.opened_at = clock:now() end
function Session:__close() self.closed = true end
core.finalise(Session)

local c = container.Container()
c:bind("clock", Clock, { lifetime = "singleton" })
c:bind("session", Session, { lifetime = "scoped", requires = { "clock" } })
c:validate()

local session
do
  local request <close> = c:open_scope()
  session = request:resolve("session")
  print(session == request:resolve("session"))
  -- Prints: true
  print(c:open_scope():resolve("session") == session)
  -- Prints: false
  print(c:resolve("clock") == request:resolve("clock"))
  -- Prints: true
end
-- Closing the scope closes its scoped services.
print(session.closed)
-- Prints: true

-- A mistake in the composition is found at boot, with every problem at once.
local broken = container.Container()
broken:bind("a", function() end, { lifetime = "transient", requires = { "b" } })
broken:bind("b", function() end, { lifetime = "transient", requires = { "a", "missing" } })
local ok, err = pcall(function() broken:validate() end)
---@cast err hecate.container.GraphError
print(ok, err.context.problems[1].context.path[1], #err.context.problems)
-- Prints: false	a	2
```

## Close services in order

A service whose instance defines `__close` is closed by its owner, in reverse order of creation. The audit closes its
scope (that is how it joined the trail); the HTTP client closes its pool when the container closes, which `Application:serve`
does when it returns.

- A scoped service, and a closable transient, are closed when the service scope that resolved them closes.
- A singleton, and a closable transient it received, are closed when the container closes.
- A transient without `__close` is never tracked.

Every close is attempted. The first error is raised afterwards, and the others are in `context.suppressed`. Closing is
idempotent, and a closed scope or container refuses `resolve`.

A scope that owns a transient closes it, so do not put a `<close>` on it yourself. To close it earlier, call
`scope:release(instance)`: it closes the instance once and stops tracking it. Releasing an instance the scope does not
track raises `ContainerError`, and so does releasing it twice. A long-lived scope keeps the closable transients it resolved
until it closes or you release them. An instance returned several times by a factory is closed once, and the instance of a
singleton, returned again by a transient factory, stays the container's.

## Construction errors

An error raised by a constructor or a factory becomes a `ConstructionError`: its `cause` is the original error,
`context.key` says which service failed and `context.path` through which chain it was reached. `CancellationError` and
`DeadlineExceededError` pass through unchanged. A constructor that returns `nil` raises `ConstructionError` too, and so
does a factory product that does not implement its interface key (`core.ConformanceError`, after being closed if it defines
`__close`). A failed construction caches nothing: the next resolution tries again.

## Replace a service in a test

`override(key, definition, options?)` replaces a binding before `validate`. Without `options` it keeps the lifetime and
`requires` of the replaced binding; with `options`, `lifetime` is required. A key that is not bound raises
`MissingBindingError`, so a misspelt key cannot create a service by accident.

`override_with_instance(key, value)` binds an existing object as a singleton without dependencies: the usual way to inject
a [fake](../../reference/glossary.md#testing). The key must be bound. For an interface key the value must implement it, or
`core.ConformanceError` is raised at the call. The container never closes that object, even one that defines `__close`:
you built it, so you close it. The new graph is validated as a whole, so an override cannot add a cycle or a captive
dependency unnoticed.

`test.boot` does this for you, as the script showed: its overrides are applied after every module has bound its own
services, so a fake takes the place of the real one whoever bound it.

## The errors

All container errors extend `core.ConfigurationError`: `ContainerError`, `DuplicateBindingError`, `MissingBindingError`,
`CycleError`, `LifetimeError`, `GraphError` and `ConstructionError`. A wrong argument raises `core.ArgumentError`. A use in
the wrong state raises `core.StateError`: a use before `validate`, `bind` or `override` after it, and any use after `close`.
In messages and `context`, an interface is shown by its name.

## Going further

- [Document your project](document-your-project.md): the last page of this part. The bookshelf is built; how do you write
  its documentation and publish it with `hecate doc`?
- [Build an application with feature modules](../make-it-serious/build-an-application.md): the `services` function of a
  feature module, and how modules order their services.
- [Test an application](../start/test-an-application.md): boot with overrides and call the API without a socket.
- [Use the HTTP client](use-the-http-client.md): the service that the container wires here.
- [Concurrency](../concurrency-and-processes/concurrency.md): scoped services as a way to avoid shared state.
- Reference: [`hecate.container`](../../reference/container/index.md).
