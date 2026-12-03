-- The application of bookshelf: a health check, the authors and the books,
-- configured by the keys of `bookshelf.settings`.
local schema = require("hecate.schema")
local hecate = require("hecate")
local authors = require("bookshelf.authors")
local books = require("bookshelf.books")
local catalogue = require("bookshelf.catalogue")
local request_context = require("bookshelf.request_context")
local settings = require("bookshelf.settings")

local app = {}

--- The route module of the health check. It names the shelf, a setting.
---@param shelf_name string
---@return hecate.kernel.RouteModule
function app.health_routes(shelf_name)
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string(), shelf = schema.string() }) },
    action = function() return { status = "ok", shelf = shelf_name } end,
  })
  return health
end

--- The route modules of the application over a catalogue. `shelf_settings`
--- is the `shelf` section of the configuration, or a plain table of the
--- same shape.
---@param shelf_settings { name: string, default_limit: integer }
---@param shelf? bookshelf.configured.Store  default: a new, empty catalogue
---@return hecate.kernel.RouteModule[]
function app.routes(shelf_settings, shelf)
  shelf = shelf or catalogue.new()
  return {
    app.health_routes(shelf_settings.name),
    authors.routes(shelf),
    books.routes(shelf, shelf_settings.default_limit),
  }
end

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
    routes = app.routes(shelf_settings),
    filters = { request_context.filter() },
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
