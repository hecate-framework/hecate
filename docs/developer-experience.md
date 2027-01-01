# Target developer experience

This document describes what using Hecate should feel like. It is the north star for
API design. Much of it exists today (version 0.1.0, Phases 0 to 3 of the [roadmap](roadmap.md); the ORM, the database drivers and
the migrations of Phase 4 are written and ship with 0.2.0). **Code below is illustrative**: names and signatures are settled by ADRs and
specifications, which take precedence. In particular, classes are declared with
`core.class` and finalised with `core.finalise` (ADR 0007), through `require "hecate.core"`; the meta-module `hecate` has no `class` alias
([OQ-57](open-questions.md), resolved).

## Installation and a new project

```sh
# One self-contained executable; it embeds Lua 5.5 and LuaRocks (ADR 0010, ADR 0029).
# Download the archive or the package of your platform from a release and verify its
# checksum (the website guide "Install hecate" gives the commands).

hecate new acme-api        # scaffolds the project (--template api|minimal, --ci github)
cd acme-api
hecate install             # resolves and installs dependencies (LuaRocks), writes hecate.lock
hecate serve --watch       # development server with reload
```

```text
$ hecate version
Hecate 0.1.0 (Lua 5.5.1, LuaRocks 3.13.0) — linux-x86_64
```

## Project layout

```text
acme-api/
  hecate.project.lua      project manifest (ADR 0009)
  hecate.lock             exact resolved versions
  main.lua                entry point: loads the configuration and serves (`hecate serve`)
  config/
    development.lua       one file per environment
    production.lua
  src/
    acme_api/
      init.lua            composition root
      users/
        module.lua        feature module: routes, services, migrations
        user.lua          entity class
        user_repository.lua
        user_controller.lua
  migrations/             (with the `migration` package)
  tests/
    users/user_controller_test.lua
  lua_modules/            project-local rocks tree (ignored by git)
```

## Manifest

```lua
-- hecate.project.lua (evaluated in an empty, sandboxed environment)
return {
  name    = "acme-api",
  version = "0.1.0",
  lua     = "5.5",
  dependencies = {
    ["hecate"]            = "~> 0.1",
    ["hecate-postgresql"] = "~> 0.2",
    ["hecate-orm"]        = "~> 0.2",
  },
  development_dependencies = {
    ["hecate-test"] = "~> 0.1",
  },
}
```

Version constraints use LuaRocks syntax as-is.

## A controller (object-oriented style)

```lua
local hecate = require "hecate"
local core   = require "hecate.core"
local schema = require "hecate.schema"
local User   = require "users.user"

---@class UserController : hecate.Controller
---@field private repository UserRepository
local UserController = core.class("UserController", hecate.Controller)

UserController.prefix       = "/users"
UserController.dependencies = { repository = "users.UserRepository" }

-- Routes are data, declared like the other class fields (`prefix`, `dependencies`).
-- Validation happens when the application boots, not at the line below.
UserController.routes = {
  {
    method     = "GET",
    path       = "/{id}",
    name       = "user.show",
    summary    = "Fetch a user",
    parameters = { path = { id = schema.integer { minimum = 1 } } },
    responses  = { [200] = schema.of(User), [404] = hecate.problem.NotFound },
    action     = "show",
  },
}
-- Equivalent: `hecate.Controller.route(UserController, { ... })` validates a declaration as soon as it
-- is written, so an error points at the faulty line.

---@param request hecate.Request
function UserController:show(request)
  local user = self.repository:find(request.parameters.path.id)   -- suspends during I/O
  if user == nil then
    return hecate.problem.NotFound { detail = "No such user." }
  end
  return user
end

core.finalise(UserController)   -- required before the class is instantiated

return UserController
```

## A route module (lightweight style)

```lua
local hecate = require "hecate"
local schema = require "hecate.schema"

local health = hecate.routes "health"

health:get "/health" {
  name      = "health.check",
  summary   = "Liveness probe",
  responses = { [200] = schema.object { status = schema.literal "ok" } },
  action    = function(request) return { status = "ok" } end,
}

return health
```

A route module may carry a path prefix and default filters. A route that declares its own
`filters` replaces the defaults (`filters = {}` removes them):

```lua
local admin = hecate.routes("admin", { prefix = "/admin", filters = { RequireAuth } })

admin:get "/users" { name = "admin.users", action = function(request) return {} end }   -- GET /admin/users, behind RequireAuth
```

Both styles produce the same route table, so validation, contracts and documentation
behave identically.

## Intended concurrency

```lua
local reactor = require "hecate.reactor"

function DashboardController:show(request)
  local user = self.users:find(request.parameters.path.id)

  local orders, rate = reactor.join(
    reactor.fork(function() return self.orders:of(user) end),
    reactor.fork(function() return self.rates:current("EUR") end)
  )

  local statistics = reactor.deadline(2.0, function()
    return self.statistics:compute(user)
  end)

  return { user = user, orders = orders, rate = rate, statistics = statistics }
end
```

## Entities and the ORM

The mapping of an entity is declared by its class-level `entity()` (the `orm.Entity` interface). An entity holds data
and knows no connection. The complete application is `examples/crud`; the guide "Use the ORM" explains it.

```lua
local core = require "hecate.core"
local schema = require "hecate.schema"
local orm = require "hecate.orm"

local Author = core.class("Author", nil, { implements = { orm.Entity } })

function Author.entity()
  return orm.entity({
    relation = "authors",
    key = { "id" },
    generated = { "id" },
    attributes = { id = schema.integer(), name = schema.string() },
  })
end

core.finalise(Author)
```

```lua
-- inside a service
local unit <close> = orm.UnitOfWork(self.pool)
local author = unit:add(core.allocate(Author))
author.name = "Ada Lovelace"
unit:commit()        -- one transaction, flushed in dependency order
```

## Tests

```lua
local test = require "hecate.test"

local UserControllerTest = test.Case("UserControllerTest")

function UserControllerTest:test_unknown_user_is_not_found()
  local client = test.boot({ routes = require("acme_api").routes() })   -- in-process client, no socket
  local response = client:get("/users/999")
  self:assert_equal(404, response.status)
end

return UserControllerTest
```

`hecate test` runs the `*_test.lua` files of the project. In test mode the kernel validates every response
against the schema its route declares.

## Contracts and documentation

```text
$ hecate contract export --format json > openapi.json
$ hecate contract diff v0.1.0        # breaking-change detection against a Git reference
$ hecate doc build                   # code reference + configuration reference + guides, static HTML
```

In development, the running application serves `/openapi.json`. A viewer such as Swagger UI
is your own wiring (the Docker images ship a compose example).
