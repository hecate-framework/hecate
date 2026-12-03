-- The settings of the application: the keys it declares, and how it loads
-- them. The framework declares its own keys (`logging`, `errors`, `server`,
-- ...) next to these.
local schema = require("hecate.schema")
local hecate = require("hecate")

local settings = {}

--- The defaults of the `shelf` section, in one place: the schema below uses
--- them, and so does an application built without a configuration.
settings.shelf_defaults = { name = "Bookshelf", default_limit = 20 }

--- The keys of the application, each a schema. A key with a default is
--- optional; a key without one is required, and the boot fails if no layer
--- gives it.
settings.properties = {
  shelf = schema.object({
    name = schema.default(schema.string({ min_length = 1, max_length = 40 }), settings.shelf_defaults.name),
    default_limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), settings.shelf_defaults.default_limit),
  }),
  database = schema.object({
    host = schema.default(schema.string(), "localhost"),
    port = schema.default(schema.integer({ minimum = 1, maximum = 65535 }), 5432),
    password = schema.string({ min_length = 1 }),
  }),
}

--- The keys whose values must never reach a log or a message.
settings.secrets = { "database.password" }

--- The options of `settings.load`: those of `hecate.config.load` that a caller
--- changes, the keys of the application being already set.
---@class bookshelf.structured.LoadOptions
---@field environment? string  the environment, instead of HECATE_ENV
---@field directory? string  the directory of the files, default `config`
---@field secrets_directory? string  where the platform mounts secret files
---@field getenv? fun(name: string): string?  reads one variable
---@field read_file? fun(path: string): string?, string?, boolean?  reads a file

--- Loads the configuration of the process. `options` are those of
--- `hecate.config.load` (`environment`, `directory`, `getenv`, ...): they
--- override what this function sets, which is how tests choose their own.
---@param options? bookshelf.structured.LoadOptions
---@return hecate.config.Configuration
function settings.load(options)
  ---@type hecate.config.LoadOptions
  local merged = { properties = settings.properties, secrets = settings.secrets }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.load_configuration(merged)
end

return settings
