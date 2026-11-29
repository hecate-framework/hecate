---
title: Your first API
description: Run the hello example, call its routes, read the code that declares them and add a route of your own.
hecate: "0.x"
lua: "5.5"
order: 1
---

# Your first API

In this tutorial you run a small JSON API, call it, read the code that declares it and add a route. It is written for
hecate 0.x and Lua 5.5, and uses `examples/hello` of the repository.

## Run it

From the root of the repository, build the `hecate` command and run the example's tests:

```sh
lua tools/run.lua build-cli
lua tools/run.lua link-modules examples/hello
```

Then, from `examples/hello`:

```sh
hecate test
HELLO_PORT=8080 hecate serve
```

The server logs the address it listens on. Leave it running and open a second terminal.

## Call it

```sh
curl -s localhost:8080/hello/Ada
curl -s -X POST localhost:8080/greetings -H 'Content-Type: application/json' -d '{"name":"Ada","language":"fr"}'
curl -s -X POST localhost:8080/greetings -H 'Content-Type: application/json' -d '{"name":""}'
```

The first call answers `{"message":"Hello, Ada!"}`. The second answers `201` with a greeting in French. The third
answers `422` with [problem details](../how-to/map-domain-errors-to-problem-details.md): the name is empty, so the
schema refuses it before your code runs.

## Read it

The whole application is one file. Each route is declared once, with its schemas; validation, the answer for a refused
request and the contract all follow from that declaration.

<!-- example: examples/hello/src/hello/init.lua -->
```lua
-- examples/hello: a small JSON API, run through `hecate.Application`.
global <const> require, pairs, assert

local core = require("hecate.core")
local schema = require("hecate.schema")
local hecate = require("hecate")

local hello = {}

local Greeting = schema.object({ message = schema.string() })
local NewGreeting = schema.object({
  name = schema.string({ min_length = 1, max_length = 40 }),
  language = schema.default(schema.string({ min_length = 2, max_length = 2 }), "en"),
})
local Created = schema.object({ id = schema.integer(), message = schema.string() })

local GREETINGS <const> = { en = "Hello", fr = "Bonjour", es = "Hola" }

--- The controller of the greetings: the declaration style with a class.
---@class hello.GreetingController: hecate.kernel.Controller
local GreetingController = core.class("GreetingController", hecate.Controller)

hecate.Controller.route(GreetingController, {
  method = "GET", path = "/hello/{name}", name = "greeting.show", action = "show", summary = "Greets a name",
  parameters = { path = { name = schema.string({ min_length = 1, max_length = 40 }) } },
  responses = { [200] = Greeting, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(GreetingController, {
  method = "POST", path = "/greetings", name = "greeting.create", action = "create", summary = "Records a greeting",
  content = { ["application/json"] = NewGreeting },
  responses = { [201] = Created, [422] = hecate.problem.UnprocessableContent },
})

local next_id = 0

-- The dispatcher validates the path parameters and the content before the
-- action runs; the `assert` calls only tell the type checker that these
-- optional fields of `Request` are set here.

---@param request hecate.http.Request
function GreetingController:show(request)
  return { message = ("Hello, %s!"):format(assert(request.parameters.path).name) }
end

---@param request hecate.http.Request
function GreetingController:create(request)
  local content = assert(request.content)
  next_id = next_id + 1
  local word = GREETINGS[content.language] or GREETINGS.en
  return hecate.respond(201, { id = next_id, message = ("%s, %s!"):format(word, content.name) })
end

core.finalise(GreetingController)

--- The route module of the health check: the lightweight declaration style.
---@return hecate.kernel.RouteModule
function hello.health_routes()
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string() }) },
    action = function() return { status = "ok" } end,
  })
  return health
end

--- Builds the application. `options` are those of `hecate.Application`
--- (for example `server`, `logger`, `signals`).
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function hello.application(options)
  local merged = { routes = { hello.health_routes(), GreetingController } }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return hello
```

Three things to notice:

- The `GET /hello/{name}` route declares a path parameter and a response schema. The action reads
  `request.parameters.path.name` as already valid.
- The `POST /greetings` route declares the content it accepts. `schema.default` fills `language` when it is missing.
- `/health` uses a route module, the lightweight style. Controllers and route modules mix freely; see
  [Build an application with feature modules](../how-to/build-an-application.md).

## Change it

Add a route to `health_routes`, for example `GET /health/version` that answers `{ version = "0.1" }`, with a response
schema `schema.object({ version = schema.string() })`. Restart the server and call it. Then check the contract:

```sh
hecate contract export --output=openapi.json
```

The new route appears in `openapi.json` with its response schema, without any extra step.

## Where next

- [Create and run a project](../how-to/create-and-run-a-project.md): the same workflow for your own project.
- [Route requests](../how-to/route-requests.md) and [Configure an application](../how-to/configure-an-application.md).
