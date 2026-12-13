---
description: Organise the growing bookshelf into feature modules - one for the catalogue, one for the statistics, one for the health check - with controllers that receive their services from the container, a composition root that lists the modules, and a boot that checks the whole assembly before the first request.
order: 6
---

# Build an application with feature modules

*My bookshelf now has books, authors, a health check and soon statistics. Where does each piece of code go, and how do the pieces find each other?*

Until now the bookshelf was a few files: schemas, a domain, two route modules. That does not scale. The books need the
catalogue. The statistics need the catalogue too. A key such as the default length of a list has to reach a route
without every file reading the configuration. This page reorganises the bookshelf of the previous pages into
**feature modules**, shows the two ways to declare routes, and shows how an object gets what it needs. The code is the
project `examples/bookshelf-structured`, which continues `examples/bookshelf-configured` of
[Configure an application](configure-an-application.md).

## 1. The shape of a growing application

The idea is to group by **feature**, not by kind of file. Everything about the catalogue (its schemas, its problems,
its domain, its routes) is in one place. The application is then a short list of such places and the code that puts
them together.

```mermaid
flowchart TD
    A["Application<br/>the composition root"] --> H["feature module<br/>health"]
    A --> C["feature module<br/>catalogue"]
    A --> S["feature module<br/>statistics"]
    C --> CC["controllers<br/>books, authors"]
    C --> CS["service<br/>Catalogue"]
    S --> SC["controller<br/>statistics"]
    S --> SS["service<br/>Statistics"]
    SS -.->|"requires"| CS
    H --> HR["route module<br/>health"]
```

Four words carry the whole page. Each is defined in the [glossary](../../reference/glossary.md#object-model-and-architecture),
and each is explained here as it appears.

- An **[action](../../reference/glossary.md#object-model-and-architecture)** is the function that serves a route.
- A **[controller or a route module](../../reference/glossary.md#object-model-and-architecture)** declares routes. They
  are two styles for the same thing.
- A **[feature module](../../reference/glossary.md#object-model-and-architecture)** is the kernel's grouping of the
  routes and the services of one feature. (The word "module" alone would be ambiguous with a Lua module, so it is always
  "feature module" here.)
- A **[service](../../reference/glossary.md#object-model-and-architecture)** is an object that the application builds
  once and hands to whoever needs it. The **container** builds it.

The project's layout follows the picture:

```text
src/bookshelf/
  init.lua                  the composition root
  settings.lua              the configuration
  request_context.lua       a global filter
  health.lua                feature module: health
  catalogue/                feature module: catalogue
    init.lua                  the module itself
    service.lua               the Catalogue service (the domain)
    schemas.lua, problems.lua
    books_controller.lua, authors_controller.lua
  statistics/               feature module: statistics
    init.lua, service.lua, controller.lua, schemas.lua
```

## 2. Two ways to declare routes

A **route module** is the light way. `hecate.routes(name)` makes a list, and you add routes to it with `get`, `post`
and the other verbs. The action is a plain function. It is right for a small feature with nothing to inject. The health
check of the bookshelf is one, wrapped in a feature module:

<!-- example: examples/bookshelf-structured/src/bookshelf/health.lua -->
```lua
-- The feature module of the health check: a route module, the lightweight
-- way to declare routes, with nothing to inject.
local schema = require("hecate.schema")
local hecate = require("hecate")

local health = {}

--- The feature module of the health check. It names the shelf.
---@param shelf_name string
---@return hecate.kernel.FeatureModule
function health.module(shelf_name)
  local routes = hecate.routes("health")
  routes:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    tags = { "operations" },
    responses = { [200] = schema.object({ status = schema.string(), shelf = schema.string() }) },
    action = function() return { status = "ok", shelf = shelf_name } end,
  })
  return { name = "health", routes = { routes } }
end

return health
```

A **feature module** is a plain table. It has a `name` (unique), and the lists it owns: here `routes`. The function takes
the name of the shelf because the action needs it, and a closure is the simplest way to give it.

A **controller** is the other style: a class that extends `hecate.Controller`, whose methods are the actions. It is
right for a feature that has a state or dependencies, because the framework builds it for you and hands it what it
asked for. This is the controller of the books:

<!-- example: examples/bookshelf-structured/src/bookshelf/catalogue/books_controller.lua -->
```lua
-- The controller of the books: one method per action. The container gives
-- each request a new instance, with its dependencies already set.
local core = require("hecate.core")
local hecate = require("hecate")
local problems = require("bookshelf.catalogue.problems")
local schemas = require("bookshelf.catalogue.schemas")

---@class bookshelf.structured.BooksController : hecate.Controller
---@field catalogue bookshelf.structured.Catalogue  the service of the shelf
---@field shelf_settings { default_limit: integer }  the `shelf` settings
local BooksController = core.class("BooksController", hecate.Controller)

BooksController.prefix = "/books"
-- Field of the controller, name of a binding of the container.
BooksController.dependencies = { catalogue = "catalogue", shelf_settings = "shelf_settings" }

hecate.Controller.route(BooksController, {
  method = "GET", path = "/", name = "books.list", action = "list",
  summary = "Lists the books, filtered by author or year",
  tags = { "books" },
  parameters = { query = schemas.BookFilter },
  responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(BooksController, {
  method = "GET", path = "/{id}", name = "books.show", action = "show",
  summary = "Shows a book",
  tags = { "books" },
  parameters = { path = { id = schemas.BookId } },
  responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(BooksController, {
  method = "POST", path = "/", name = "books.create", action = "create",
  summary = "Adds a book",
  tags = { "books" },
  content = { ["application/json"] = schemas.NewBook },
  responses = {
    [201] = schemas.Book,
    [409] = problems.DuplicateIsbn,
    [422] = hecate.problem.UnprocessableContent,
  },
})

---@param request hecate.Request
function BooksController:list(request)
  local filter = assert(request.parameters.query)
  filter.limit = filter.limit or self.shelf_settings.default_limit
  return self.catalogue:list_books(filter)
end

---@param request hecate.Request
function BooksController:show(request)
  return self.catalogue:find_book(assert(request.parameters.path).id)
end

---@param request hecate.Request
function BooksController:create(request)
  return hecate.respond(201, self.catalogue:add_book(assert(request.content)))
end

core.finalise(BooksController)

return BooksController
```

Read it in four parts.

- **The class.** `core.class("BooksController", hecate.Controller)` declares a class that derives from the framework's
  base. `core.finalise` at the end closes it. This is the object model of hecate, the same one in every package.
- **The prefix.** `prefix = "/books"` is put in front of the path of every route of the class. The path `/` stands for
  the prefix itself, so `GET /` is `GET /books`, and `/{id}` is `/books/{id}`.
- **The routes.** `hecate.Controller.route(Class, spec)` declares one route, with the same fields as a route of a route
  module (`name`, `summary`, `parameters`, `content`, `responses`) plus `method`, `path` and `action`, which names a
  **method** of the class. The routes are data: the application reads them at boot, which is how it checks them and how
  the contract is made. The new field `tags` groups the operations in the contract.
- **The actions.** Each method receives the request and returns what a route module's function returns: a table (answered
  `200`), `hecate.respond(201, value)` for another status, or a problem. `request.parameters.query` and
  `request.content` are already valid, as before.

The most important line is `dependencies`. It says: before a method runs, set the field `catalogue` to the service bound
under the name `"catalogue"`, and the field `shelf_settings` to the one bound under `"shelf_settings"`. The controller
never looks anything up. It receives. A new instance is built **for each request**, so a field is never shared between
two requests unless the service is.

> [!NOTE] See more: route declarations
> A route has more fields than these (`filters`, `security`, `deprecated`, `content_optional`), and a route module takes
> a `prefix` and `filters` too. [Route requests](../handle-real-traffic/route-requests.md) covers the declarations, the
> path templates and the order the router tries them in.

## 3. Services and the container

The books controller needs the shelf: the books and authors that were added. Where does it live? In a **service**, an
object that the application builds once, with the lifetime it needs. The domain of the bookshelf is now a class,
`Catalogue`, in `catalogue/service.lua`. Its shape is this:

```lua
local Catalogue = core.class("Catalogue")

function Catalogue:init() self._authors, self._books, self._isbns = {}, {}, {} end
function Catalogue:add_book(new) ... end -- raises UnknownAuthor, DuplicateIsbn
function Catalogue:find_book(id) ... end -- returns the book, or the 404 problem
```

Its methods are those of `catalogue.lua` of the previous pages, with the shelf as `self` instead of an argument. It still
knows nothing about HTTP. Who builds it, and who gives it to the controller? The **container**. It is an object that
knows how to build each service and what each one needs, and that checks the whole graph before anything runs. You
**bind** a service under a name, with a **lifetime**: `singleton` is built once for the process, `scoped` once per
request, `transient` every time it is asked for. The bookshelf wants one shelf for the whole process, so the catalogue
is a singleton.

> [!NOTE] See more: the container
> A binding has a key, a definition (a class or a factory function), a lifetime and a list of what it `requires`.
> [Use the container](../handle-real-traffic/use-the-container.md) explains the three lifetimes, how scoped services
> are closed at the end of a request, the warnings, and how a test replaces a service with a fake.

## 4. The feature module: services and routes together

The catalogue feature module lists what the catalogue owns: its service and its controllers.

<!-- example: examples/bookshelf-structured/src/bookshelf/catalogue/init.lua -->
```lua
-- The feature module of the catalogue: its services and its controllers, in
-- one table that the application lists.
local Catalogue = require("bookshelf.catalogue.service")
local AuthorsController = require("bookshelf.catalogue.authors_controller")
local BooksController = require("bookshelf.catalogue.books_controller")

---@type hecate.kernel.FeatureModule
local catalogue = {
  name = "catalogue",
  -- One catalogue for the process: books and authors live in it.
  services = function(container)
    container:bind("catalogue", Catalogue, { lifetime = "singleton" })
  end,
  routes = { AuthorsController, BooksController },
}

return catalogue
```

`services` is a function that receives the container and binds the services of the feature. `routes` lists the
controllers and the route modules. A module may also list `filters` (they apply to its routes only) and `requires`.

The statistics module shows `requires`. The statistics count the books of each author, so they need the catalogue:

<!-- example: examples/bookshelf-structured/src/bookshelf/statistics/init.lua -->
```lua
-- The feature module of the statistics. It reads the catalogue, so it
-- `requires` that module: the kernel starts the catalogue first and refuses
-- the application when the catalogue is missing.
local Statistics = require("bookshelf.statistics.service")
local StatisticsController = require("bookshelf.statistics.controller")

---@type hecate.kernel.FeatureModule
local statistics = {
  name = "statistics",
  requires = { "catalogue" },
  services = function(container)
    container:bind("statistics", Statistics, { lifetime = "singleton", requires = { "catalogue" } })
  end,
  routes = { StatisticsController },
}

return statistics
```

There are two different `requires`, and it is worth separating them. The one in the **module** (`requires = { "catalogue" }`)
says that the catalogue **module** must be started before this one: the kernel orders the modules and rejects a missing
module and a cycle. The one in the **binding** says that the `Statistics` constructor receives the service bound
as `"catalogue"`: its `init(catalogue)` gets it as an argument. Dependencies are written down, never guessed from the
names of parameters.

## 5. The composition root

Somewhere, one piece of code must know every module and put them together. This is the **composition root**. It is the
only place that knows the whole application, and it is short. This is `src/bookshelf/init.lua`:

<!-- example: examples/bookshelf-structured/src/bookshelf/init.lua -->
```lua
-- The composition root of bookshelf: the one place that knows every feature
-- module and every service, and puts them together.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local health = require("bookshelf.health")
local request_context = require("bookshelf.request_context")
local settings = require("bookshelf.settings")
local statistics = require("bookshelf.statistics")

local app = {}

--- The options of the application: `options` are those of
--- `hecate.Application`, and win over what this function sets. Without a
--- `configuration` the shelf takes its default settings: `hecate contract
--- export` builds the application that way, and a contract needs no database
--- password.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.ApplicationOptions
function app.options(options)
  options = options or {}
  local configuration = options.configuration
  local shelf_settings = configuration and configuration:get("shelf") or settings.shelf_defaults
  local merged = {
    -- The services of the application itself: its settings, as a service,
    -- so that a controller asks for them like any other.
    services = function(container)
      container:bind("shelf_settings", function() return shelf_settings end, { lifetime = "singleton" })
    end,
    -- The global filters see every request, even one that matches no route.
    filters = { request_context.filter() },
    -- The feature modules, in any order: `requires` decides the order.
    modules = { statistics, health.module(shelf_settings.name), catalogue },
  }
  for key, value in pairs(options) do merged[key] = value end
  return merged
end

--- Builds the application. `options` are those of `app.options`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  return hecate.Application(app.options(options))
end

return app
```

Three things are worth noticing.

- **The modules are listed in any order**, and the statistics even come first. The kernel orders them by `requires`
  (the catalogue, then the statistics, then the others in the order given).
- **The shelf configuration is a service.** Where the previous page gave the default `limit` to a route module as an argument,
  here the root binds the `shelf` section of the configuration as `"shelf_settings"`, and a controller asks for it
  like any service. No controller reads the configuration. This also means that a test can replace the configuration
  without touching the controller.
- **The root has options, not a hidden global state.** The function returns the options of `hecate.Application` and the
  caller may override any of them: the tests pass a logger, the production entry point passes the server, and the
  contract export passes the `openapi` option.

`services` of the application runs before the `services` of the modules, then the kernel validates the whole graph. The
global `filters` wrap every request, including one that matches no route. The next page of the part, on the contract,
adds the `openapi` option in `main.lua`.

## 6. Everything is checked at boot

A mistake in the assembly must be found when the application starts, not when the first client reaches the faulty route.
The script `tour/structure.lua` shows the assembly working, then breaking in two ways. Run it from the project
directory with `hecate run tour/structure.lua`.

<!-- example: examples/bookshelf-structured/tour/structure.lua -->
```lua
-- How the bookshelf is put together: feature modules, controllers, services
-- and the order in which they start. Run it from the project directory:
-- `hecate run tour/structure.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")
local bookshelf = require("bookshelf")
local statistics = require("bookshelf.statistics")

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

reactor.run(function()
  local client, app = test.boot(bookshelf.options({ logger = quiet }))

  -- The route table that `boot` built, in the order of the modules. The
  -- catalogue starts before the statistics, which require it, although the
  -- application lists the statistics first.
  for _, entry in ipairs(app.entries) do
    print(entry.method, entry.path, entry.name, entry.origin)
    -- Prints: GET	/authors	authors.list	controller AuthorsController
    -- POST	/authors	authors.create	controller AuthorsController
    -- GET	/books	books.list	controller BooksController
    -- GET	/books/{id}	books.show	controller BooksController
    -- POST	/books	books.create	controller BooksController
    -- GET	/statistics	statistics.show	controller StatisticsController
    -- GET	/health	health.check	route module health
  end

  -- Three features, one shelf. The books controller and the statistics
  -- service receive the same catalogue from the container.
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/authors", { json = { name = "Jane Austen" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(json.encode(client:get("/statistics"):read_json(), { pretty = true, canonical = true }))
  -- Prints: {
  --   "authors": 2,
  --   "books": 1,
  --   "per_author": [
  --     {
  --       "author_id": 1,
  --       "books": 1,
  --       "name": "Frank Herbert"
  --     },
  --     {
  --       "author_id": 2,
  --       "books": 0,
  --       "name": "Jane Austen"
  --     }
  --   ]
  -- }

  -- The singleton is one object for the whole process.
  local shelf = app.container:resolve("catalogue")
  print(shelf == app.container:resolve("catalogue"), shelf:authors()[2].name)
  -- Prints: true	Jane Austen

  -- A test replaces a service by its binding name; no controller changes.
  local fake = {
    find_book = function() return hecate.problem.Gone({ detail = "Withdrawn." }) end,
  }
  local faked = test.boot(bookshelf.options({ logger = quiet }), {
    { key = "catalogue", value = fake },
  })
  local gone = faked:get("/books/1")
  print(gone.status, gone:read_json().detail)
  -- Prints: 410	Withdrawn.
end)

-- A module that needs another one: the application refuses to boot without
-- it, and says which. Nothing waits for the first request.
local alone = hecate.Application({ modules = { statistics } })
local _, missing = pcall(alone.boot --[[@as function]], alone)
print(core.name(getmetatable(missing)), missing.context.reason, missing.context.module)
-- Prints: ModuleError	missing_dependency	statistics

-- A controller that names a service nobody bound is refused at boot too.
local Orphan = core.class("Orphan", hecate.Controller)
Orphan.dependencies = { clock = "clock" }
hecate.Controller.route(Orphan, {
  method = "GET", path = "/orphan", name = "orphan.show", action = "show",
})
function Orphan:show() return {} end
core.finalise(Orphan)

local broken = hecate.Application({ routes = { Orphan } })
local _, unbound = pcall(broken.boot --[[@as function]], broken)
print(unbound.context.reason, unbound.context.field)
-- Prints: unknown_dependency	dependencies.clock
```

Read the prints in order.

The first block is the **route table** that the application built, in the order of its modules: the catalogue's
controllers, then the statistics, then the health check. Notice the last column: the origin of each route is a controller
or a route module, and the names (`books.list`, `statistics.show`) are the ones that will become the `operationId` of the
contract.

The statistics then count a shelf that the books controller filled, which proves that both received the same catalogue.
The next line proves it differently: the container's singleton is one object. Then comes the payoff of naming a binding:
a test passes `{ key = "catalogue", value = fake }` to `test.boot`, and the controller, unchanged, now answers
`410 Withdrawn.` from the fake. (The statistics service received the fake too, since it is built from the binding.)

The last two prints are the failures at boot. An application whose module `statistics` is missing the module it
`requires` does not start: the error is a `ModuleError` with the reason `missing_dependency`. A controller that names a
service nobody bound fails with `unknown_dependency` at `dependencies.clock`, found **at boot**, not at the first
request. A cycle between modules is refused the same way, and so is a cycle or a missing key in the container graph, with
every problem at once.

## 7. A warning about the shelf in memory

The catalogue keeps its books in memory, in one object per process. With one process this is correct. With several
**workers**, which is the default of `hecate serve` in production, each worker is a separate process with a separate
shelf: a book added through one worker is not seen by the others, and a request for it may fail with a `404` or a
`422` depending on which worker answers. Run the bookshelf with one worker (`hecate serve --workers 1`, or the key
`server.workers`) until its shelf is in a database. This is a property of the example, not of the framework: a service
that keeps its state elsewhere has no such limit.

## What you have now

The bookshelf has three feature modules. The catalogue and the statistics own a service and a controller, the health
check is a route module, and one root assembles them. A controller receives its services by name, the configuration is a
service, and a mistake in the assembly stops the boot with a precise reason. A test can replace any service by its name.

## Going further

- [Serve and export the contract](serve-and-export-the-contract.md): the next page. Every route you declared, with its
  `name` and its `tags`, becomes an OpenAPI document that clients read.
- [Before going to production](before-going-to-production.md): the checklist that closes this part, including what
  changes when there are several workers.
- [Use the container](../handle-real-traffic/use-the-container.md): lifetimes, scoped services closed at the end of a
  request, the validation of the graph, and the fakes of a test in depth.
- [Route requests](../handle-real-traffic/route-requests.md): path templates, the order the router tries routes in, and
  the other fields of a declaration.
- [Filters](../handle-real-traffic/filters.md): attach authentication or CORS to the whole application, to one feature
  module, to one controller, or to one route.
- [Test an application](../start/test-an-application.md): the fakes of `test.boot`, as the tests of the project use them.
- [Key concepts](../discover/key-concepts.md): where modules, controllers and the container sit in the whole picture.

## Going deeper

### The order of the filters

Filters wrap the action from the outside in. The order is: the global filters of the application, then the filters of
the feature module, then those of the controller (its `filters` field), then those of the route. The global filters see
every request, including the `404`, `405` and `400` answers of requests that match no route. The filters of a feature
module apply to its routes only.

### Route module options

`hecate.routes(name, options)` takes `prefix` (the same rule as the prefix of a controller) and `filters` (applied to
every route of the module). A feature module holds any mix of controllers and route modules in `routes`, in the order
you want them in the route table.

### What a controller does not inherit

`prefix` and the route declarations belong to the class that declares them: a subclass of a controller does not inherit
the prefix or the routes of its superclass. A class may also declare its routes in a field `routes = { spec, ... }`
instead of calling `hecate.Controller.route`.

### Without feature modules

A small application does not need them: `hecate.Application({ routes = { ... } })` takes route modules and controllers
directly, as the earlier pages of this part did, together with `services` and `filters`. Move to feature modules when a
second feature appears, or when two groups of routes need different filters or services.
