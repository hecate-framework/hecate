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
