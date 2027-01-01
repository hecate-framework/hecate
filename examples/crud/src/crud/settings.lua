-- The keys the application declares, and how it loads them.
local schema = require("hecate.schema")
local hecate = require("hecate")

local settings = {}

settings.properties = {
  database = schema.object({
    url = schema.optional(schema.string({ min_length = 1 })),
    pool_size = schema.default(schema.integer({ minimum = 1 }), 10),
  }),
}

--- What a caller changes in the loading: the tests choose their directory
--- and their variables.
---@class crud.LoadOptions
---@field directory? string
---@field getenv? fun(name: string): string?

---@param options? crud.LoadOptions
---@return hecate.config.Configuration
function settings.load(options)
  ---@type hecate.config.LoadOptions
  local merged = {
    properties = settings.properties,
    secrets = { "database.url" },
  }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.load_configuration(merged)
end

return settings
