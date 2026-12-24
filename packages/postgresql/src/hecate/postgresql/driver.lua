-- The `hecate.sql.Driver` of PostgreSQL.
global <const> require

local core = require("hecate.core")
local sql = require("hecate.sql")
local connect = require("hecate.postgresql.connect").connect

--- The PostgreSQL driver: a factory of connections, the `hecate.sql.Driver` that `sql.Pool` takes.
---@class hecate.postgresql.Driver
---@overload fun(defaults?: hecate.postgresql.ConnectOptions): hecate.postgresql.Driver
local Driver = core.class("Driver", nil, { implements = { sql.Driver } })

--- Creates the driver; `defaults` are options every connection gets (those of the target win).
---@param defaults? hecate.postgresql.ConnectOptions
function Driver:init(defaults) self._defaults = defaults or {} end

--- Opens a connection (*suspends*): `target` is a URL or an options table (`postgresql.connect`).
---@async
---@param target string|hecate.postgresql.ConnectOptions
---@return hecate.postgresql.Connection
function Driver:connect(target) return connect(target, nil, self._defaults) end

--- What the driver reports before any connection: the dialect and its capabilities (the version is the connection's).
---@return { dialect: string, version: string|nil, capabilities: table }
function Driver:descriptor()
  return { dialect = "postgresql", capabilities = { returning = true, prepared_statements = true, savepoints = true,
    copy = true, listen_notify = true } }
end

return core.finalise(Driver)
