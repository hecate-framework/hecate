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
