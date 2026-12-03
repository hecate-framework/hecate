-- The feature module of the health check: a route module, the lightweight
-- way to declare routes, with nothing to inject.
local schema = require("hecate.schema")
local hecate = require("hecate")

local health = {}

--- The feature module of the health check. It names the shelf.
---@param shelf_name string
---@return hecate.kernel.FeatureModule
function health.module(shelf_name)
  local routes = hecate.routes("health")
  routes:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    tags = { "operations" },
    responses = { [200] = schema.object({ status = schema.string(), shelf = schema.string() }) },
    action = function() return { status = "ok", shelf = shelf_name } end,
  })
  return { name = "health", routes = { routes } }
end

return health
