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
