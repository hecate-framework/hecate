-- The application of bookshelf: a health check, the authors and the books.
local schema = require("hecate.schema")
local hecate = require("hecate")
local authors = require("bookshelf.authors")
local books = require("bookshelf.books")
local catalogue = require("bookshelf.catalogue")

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

--- The route modules of the application over a catalogue.
---@param shelf? shipped.Store  default: a new, empty catalogue
---@return hecate.kernel.RouteModule[]
function app.routes(shelf)
  shelf = shelf or catalogue.new()
  return { app.health_routes(), authors.routes(shelf), books.routes(shelf) }
end

--- Builds the application. `options` are those of `hecate.Application`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  -- The contract is served at `/openapi.json` in development only (the
  -- default of the `openapi` option), for the viewer of the guide.
  local merged = {
    routes = app.routes(),
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return app
