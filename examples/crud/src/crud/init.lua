-- The composition root: the database, the service and the routes.
local hecate = require("hecate")
local Catalogue = require("crud.catalogue")
local database = require("crud.database")
local routes = require("crud.routes")

local app = {}

--- The options of `hecate.Application`; `options` win over what is set here.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.ApplicationOptions
function app.options(options)
  options = options or {}
  local configuration = options.configuration
  local container
  local merged = {
    services = function(given)
      container = given
      given:bind("catalogue", function()
        local settings = assert(configuration, "crud needs a configuration")
        -- a secret is wrapped, so that it cannot reach a log by accident
        local secret = settings:get("database.url")
        local url = secret and secret:reveal()
          or os.getenv("HECATE_DATABASE_URL")
        if not url then
          error("crud: set HECATE_DATABASE_URL to the URL of the database")
        end
        local pool = database.pool(url, settings:get("database.pool_size"))
        return Catalogue(pool)
      end, { lifetime = "singleton" })
    end,
    routes = { routes(function() return container:resolve("catalogue") end) },
  }
  for key, value in pairs(options) do merged[key] = value end
  return merged
end

---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  return hecate.Application(app.options(options))
end

return app
