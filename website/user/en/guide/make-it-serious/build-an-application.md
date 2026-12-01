---
description: Build an application with hecate.Application - feature modules that group controllers and route modules, answers with hecate.respond, failures as problems, and booting the application.
order: 6
---

# Build an application with feature modules

This guide shows how to assemble an application with `hecate.Application`: group the routes of each feature in a
[feature module](../../reference/glossary.md#object-model-and-architecture), answer with `hecate.respond`, report
failures as [problem details](map-domain-errors-to-problem-details.md) and boot the result. It assumes you know how to [route requests](../handle-real-traffic/route-requests.md).

## Declare the routes of a feature

A feature declares its routes in one of two styles, and a module may hold both:

- a **controller**, a class that extends `hecate.Controller`, with one method per action;
- a **route module**, created by `hecate.routes(name)`, with `get`, `post` and the other verbs.

The request reaches an action after the dispatcher validated the path parameters and the content against the schemas
of the route, so the action reads `request.parameters.path` and `request.content` as already valid.

## Answer from an action

- Return a table (or any value the response schema accepts): the answer is `200` with a JSON body.
- Return `hecate.respond(status, body)` for another status, such as `201`.
- Return a problem, or raise one from any depth, to answer `application/problem+json`.

## Group the features and boot

Pass one entry per feature in the `modules` option. Each entry has a `name`, its `routes` and optionally `filters`
(see [Filters](../handle-real-traffic/filters.md)). `app:boot()` builds the route table, composes the chains and returns the function that
serves one request, which is what the example calls:

<!-- example: packages/hecate/examples/hecate.Application.feature_modules.lua -->
```lua
-- An application built from feature modules: each module groups the routes
-- of one feature (a controller or a route module), answers with
-- `hecate.respond` and reports failures as problems (RFC 9457).
local core = require("hecate.core")
local http = require("hecate.http")
local schema = require("hecate.schema")
local hecate = require("hecate")

local Book = schema.object({ id = schema.integer(), title = schema.string() })
local NewBook = schema.object({ title = schema.string({ min_length = 1 }) })

-- Feature "catalogue": a controller, the declaration style with a class.
local Books = core.class("Books", hecate.Controller)
hecate.Controller.route(Books, {
  method = "POST", path = "/books", name = "book.create", action = "create",
  content = { ["application/json"] = NewBook },
  responses = { [201] = Book, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(Books, {
  method = "GET", path = "/books/{id}", name = "book.show", action = "show",
  parameters = { path = { id = schema.integer() } },
  responses = { [200] = Book, [404] = hecate.problem.NotFound },
})

local books, last_id = {}, 0

function Books:create(request)
  last_id = last_id + 1
  books[last_id] = { id = last_id, title = assert(request.content).title }
  -- A status other than 200 goes through `hecate.respond`.
  return hecate.respond(201, books[last_id])
end

function Books:show(request)
  local book = books[assert(request.parameters.path).id]
  -- Returning a problem answers application/problem+json.
  if book == nil then return hecate.problem.NotFound { detail = "No such book." } end
  return book
end
core.finalise(Books)

-- Feature "health": a route module, the lightweight declaration style.
local health = hecate.routes("health")
health:get("/health", {
  name = "health.check",
  responses = { [200] = schema.object({ status = schema.string() }) },
  action = function() return { status = "ok" } end,
})

local app = hecate.Application({
  modules = {
    { name = "catalogue", routes = { Books } },
    { name = "health", routes = { health } },
  },
})
local serve = app:boot()

local function call(method, target)
  return serve(http.Request({ method = method, target = target, fields = http.Fields() }))
end

print(call("GET", "/health").status)
-- Prints: 200
print(call("GET", "/books/7").status)
-- Prints: 404
print(call("GET", "/books/abc").status)
-- Prints: 422
```

To serve over the network, call `app:serve()` instead (see [Serve HTTP](../handle-real-traffic/serve-http.md)), and to export the contract
see [Serve and export the contract](serve-and-export-the-contract.md).
