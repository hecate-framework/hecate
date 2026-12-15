---
description: What each file and folder of a hecate project is for, how a request travels through them, which ones you edit, and which ones hecate creates for you.
order: 4
---

# Anatomy of a project

*What is each file of my project for, and which ones will I touch?*

You created the bookshelf project and changed it without reading most of it. This page opens every file once. When it
ends you know where to put a new route, a new key, a new test, and why some folders appear that you did not
write.

## The map

```mermaid
flowchart TD
    P["bookshelf/"] --> M["hecate.project.lua<br/>manifest"]
    P --> E["main.lua<br/>entry point"]
    P --> S["src/bookshelf/<br/>application"]
    P --> C["config/<br/>settings"]
    P --> T["tests/<br/>tests"]
    P --> D["docs/<br/>documentation"]
    P -.-> G["created by hecate<br/>lua_modules, hecate.lock"]
```

Three folders hold what you write every day: `src/`, `tests/` and `config/`. The manifest and `main.lua` change
rarely. The dotted box holds what hecate writes for you.

## The manifest: `hecate.project.lua`

The manifest tells the `hecate` command what the project is. It is a Lua file that returns a table:

<!-- example: examples/bookshelf-first-project/hecate.project.lua -->
```lua
return {
  name = "bookshelf",
  version = "0.1.0",
  lua = "5.5",
  dependencies = {
    hecate = "~> 0.1",
  },
  -- Needed by `hecate test` and `hecate doc build`, and not part of what the
  -- application runs on.
  development_dependencies = {
    ["hecate-test"] = "~> 0.1",
    ["hecate-doc"] = "~> 0.1",
  },
  -- `hecate doc build`: the conventional layout (guides in docs/, sources in
  -- src/, the sites in docs/dist/).
  doc = {
    guides_dir = "docs",
    output_dir = "docs/dist",
    sources_dir = "src",
    package_name = "bookshelf",
  },
  contract = { title = "bookshelf", version = "0.1.0" },
}
```

- `name` and `version` identify the project. The name also gives the name of the Lua module that holds your
  application: `bookshelf` here. A name such as `my-api` gives the module `my_api`, because a module name cannot hold a
  hyphen.
- `lua` is the Lua line the project targets.
- `dependencies` lists the libraries the project needs, as constraints. `"~> 0.1"` accepts any version `0.1.x`.
  `hecate install` resolves them, installs them in `lua_modules/` and writes the exact versions to `hecate.lock`. Commit
  the lock: with `hecate install --frozen`, another machine gets exactly the same versions.
- `development_dependencies` lists what only the work around the application needs: `hecate-test` for `hecate test` and
  `hecate-doc` for `hecate doc build`. `hecate install` installs them too; the application does not run on them.
- `doc` says where the documentation lives. You can leave it as it is.
- `contract` gives the title and the version that `hecate contract export` writes in the OpenAPI document.

## The entry point: `main.lua`

`hecate serve` runs this file. It is short on purpose:

<!-- example: examples/bookshelf-first-project/main.lua -->
```lua
-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory (port from PORT, default 8080).
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local config = require("hecate.config")
local bookshelf = require("bookshelf")

-- The configuration: `config/<environment>.lua` and the `HECATE_*`
-- variables (`hecate serve --workers N` sets `HECATE_SERVER__WORKERS`).
-- Declare the keys of the application in `properties`.
local configuration = config.load({ properties = {} })
local port = tonumber(os.getenv("PORT") or "") or 8080
local app = bookshelf.application({ configuration = configuration, server = { host = "127.0.0.1", port = port } })
reactor.run(function() app:serve() end)
```

It does five things, in order:

1. It adds `src/` to the places where Lua looks for modules, so that `require("bookshelf")` finds your application.
2. It loads the **configuration**: the keys of the current environment, merged with the defaults and with the
   environment variables.
3. It reads the port from the variable `PORT`, 8080 by default.
4. It builds the application with `bookshelf.application`, a function that you own (see the next section).
5. It starts the **reactor**, the loop that waits for network events and runs your code, and asks the application to
   serve inside it. The call returns when you press Ctrl+C.

The host `127.0.0.1` makes the server reachable from your machine only. To accept connections from elsewhere, for
example from a container, you set `host = "0.0.0.0"`. [Limits, timeouts and TLS](../ship-it/http-limits-timeouts-and-tls.md)
and [Deliver to a server](../ship-it/deliver-to-a-server.md) explain when and how.

> [!NOTE] See more: the reactor
> A reactor lets one process serve many connections at once without threads: when your code waits for the network or the
> disk, it hands control back and another request runs. You write code that reads like a straight line.
> [Key concepts](../discover/key-concepts.md) draws it, and [Concurrency](../concurrency-and-processes/concurrency.md)
> shows how to use it yourself.

## Your application: `src/bookshelf/`

This folder is the Lua module `bookshelf`. Its `init.lua` is what `require("bookshelf")` loads:

<!-- example: examples/bookshelf-first-project/src/bookshelf/init.lua -->
```lua
-- The application of bookshelf: a health check and the books.
local schema = require("hecate.schema")
local hecate = require("hecate")
local books = require("bookshelf.books")

local app = {}

--- The route module of the health check.
---@return hecate.kernel.RouteModule
function app.health_routes()
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string() }) },
    action = function() return { status = "ok" } end,
  })
  return health
end

--- The route modules of the application over a store.
---@param store? bookshelf.Store  default: a new, empty store
---@return hecate.kernel.RouteModule[]
function app.routes(store)
  return { app.health_routes(), books.routes(store or books.store()) }
end

--- Builds the application. `options` are those of `hecate.Application`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  local merged = { routes = app.routes() }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return app
```

This file is the **composition root**: the one place where the parts are assembled into an application.

- `health_routes` declares the health check, a route that answers `{"status":"ok"}`. A load balancer or a script calls
  it to know that the process is alive.
- `routes` collects the route modules. When you add a feature, you add its routes to this list.
- `application` builds a `hecate.Application` from the routes and from the options that `main.lua` passes
  (configuration, server). The tests call `routes` and boot their own application. The `hecate contract export` command
  calls `application`: that is why a project must offer the function `application(options)` in the module that
  carries its name.

The other two files of the folder are the two you wrote in the tutorial. `schemas.lua` holds the schemas of the API,
the declarations of what comes in and what goes out. `books.lua` holds the routes of the books and their actions. The
split is a habit, not a rule: the framework does not care in which file a schema or a route is written.

```mermaid
flowchart TD
    M["main.lua"] -->|"require"| I["bookshelf/init.lua"]
    I -->|"routes"| H["health route"]
    I -->|"routes"| B["bookshelf/books.lua"]
    B -->|"uses"| S["bookshelf/schemas.lua"]
```

The arrows show who needs whom. A request follows the other direction at run time: the application's router finds the
route in `books.lua`, and the schemas of `schemas.lua` check what the route receives.

> [!NOTE] See more: growing the structure
> One file per feature is enough for a small API. When the application grows, you group the routes, the services they
> use and their configuration into **feature modules**. [Build an application with feature modules](../make-it-serious/build-an-application.md)
> shows the structure, and [Route requests](../handle-real-traffic/route-requests.md) the controllers, the other way
> to declare routes.

## The configuration: `config/`

The folder holds one file per environment. The generated ones are the same:

<!-- example: examples/bookshelf-first-project/config/development.lua -->
```lua
-- Configuration of the development environment
-- (`hecate serve --env development`): one process.
return {
  server = { workers = 1 },
}
```

A configuration file returns a table of keys. `hecate serve --env development` reads this one, so the application
serves from a single process. `config/test.lua` does the same for the tests. There is no `production.lua`: production
uses the defaults, which start several worker processes, and the values that you do not want in a file (a database
password, a key) come from environment variables. The configuration is layered, in increasing precedence: the defaults, then
`config/default.lua` if you write one, then the file of the environment, then the environment variables.

See more in [Configure an application](../make-it-serious/configure-an-application.md): the layers, how to declare
your own keys, how secrets are kept out of logs, and how the application refuses to start on a wrong value.

## The tests: `tests/`

Every file whose name ends in `_test.lua` is a test file. `hecate test` runs them all. The file you wrote,
`tests/books_test.lua`, boots the application in the test and calls it like a client. [Test an application](test-an-application.md)
goes further.

## The documentation: `docs/`

`hecate doc build` turns the Markdown pages of `docs/maintainer/en/` into a small static site, and adds a reference of
your code made from the comments of `src/`. The folder holds `site.lua`, the configuration of the site (its title, its
base path), and one first page. These pages are written for the people who work on the project. The command and its
output are in [Everyday commands](create-and-run-a-project.md).

## The files around

- `README.md` is the first page of the project in a repository. Keep it short: what the project does and how to run it.
- `.gitignore` already lists what git must not track: `lua_modules/`, `.hecate/`, `docs/dist/`, and the files that may
  hold secrets (`.env`, `config/local.lua`).

## What hecate creates for you

- `lua_modules/` holds the libraries that `hecate install` downloaded. It can be deleted and recreated at any time.
- `hecate.lock` records the exact versions installed. You commit it.
- `docs/dist/` is where `hecate doc build` writes the site.
- `openapi.json` is the contract, if you exported it. You commit it: `hecate contract diff` compares it with the
  application to tell you which change breaks the clients.

You do not edit any of them by hand.

## Going further

- [Everyday commands](create-and-run-a-project.md): what you type every day: test, serve with a watcher, export the
  contract, build the documentation, keep the dependencies up to date.
- [Test an application](test-an-application.md): the assertions, fakes, the coverage of routes and the checks over
  generated values.
- [Validate input with schemas](../make-it-serious/validate-with-schemas.md): add rules to the schemas of `schemas.lua`
  and see what the client receives.
- [Configure an application](../make-it-serious/configure-an-application.md): your own keys, per environment.
- [Build an application with feature modules](../make-it-serious/build-an-application.md): where to put the code of a
  second and a third feature.
