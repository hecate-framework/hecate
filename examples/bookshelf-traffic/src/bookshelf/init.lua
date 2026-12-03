-- The application of bookshelf: a health check, the authors, the books, the
-- filters, and the details that another service provides.
local schema = require("hecate.schema")
local hecate = require("hecate")
local authors = require("bookshelf.authors")
local books = require("bookshelf.books")
local catalogue = require("bookshelf.catalogue")
local covers = require("bookshelf.covers")
local details = require("bookshelf.details")
local filters = require("bookshelf.filters")
local services = require("bookshelf.services")
local transfer = require("bookshelf.transfer")

local app = {}

--- What the application is given from outside.
---@class traffic.Settings
---@field tokens table<string, string>  bearer token to user name
---@field cors_origin string  the one origin a browser may call from
---@field lookup_url string  where the ISBN lookup service is
---@field lookup_timeout number  seconds one lookup may take

---@type traffic.Settings
app.DEFAULTS = {
  tokens = { ["s3cret"] = "ada" },
  cors_origin = "https://shelf.example",
  lookup_url = "http://127.0.0.1:9000",
  lookup_timeout = 2,
}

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
---@param shelf traffic.Store
---@param settings traffic.Settings
---@return hecate.kernel.RouteModule[]
function app.routes(shelf, settings)
  local protect = filters.authenticate(settings.tokens)
  return {
    app.health_routes(),
    filters.me_routes(protect),
    authors.routes(shelf, protect),
    books.routes(shelf, protect),
    transfer.routes(shelf, protect),
    covers.routes(shelf, protect),
    details.routes(),
  }
end

--- The options of `hecate.Application` for the bookshelf: the route
--- modules, the global filters and the services. `settings` completes
--- `app.DEFAULTS`. `test.boot` takes these options too.
---@param settings? table
---@return hecate.kernel.ApplicationOptions
function app.options(settings)
  local merged = {}
  for key, value in pairs(app.DEFAULTS) do merged[key] = value end
  for key, value in pairs(settings or {}) do merged[key] = value end
  ---@cast merged traffic.Settings
  local shelf = catalogue.new()
  return {
    routes = app.routes(shelf, merged),
    filters = { filters.cors(merged.cors_origin) },
    services = function(binder)
      services.bind(binder, {
        shelf = shelf,
        lookup_url = merged.lookup_url,
        lookup_timeout = merged.lookup_timeout,
      })
    end,
  }
end

--- Builds the application, as the commands of `hecate` expect: `options` are
--- those of `hecate.Application`, and complete those of `app.options`.
---@param options? hecate.kernel.ApplicationOptions
---@param settings? table  completes `app.DEFAULTS`
---@return hecate.kernel.Application
function app.application(options, settings)
  local all = app.options(settings)
  for key, value in pairs(options or {}) do all[key] = value end
  return hecate.Application(all)
end

return app
