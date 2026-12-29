-- The `hecate.sql.Driver` of MySQL and MariaDB.
global <const> require

local core = require("hecate.core")
local sql = require("hecate.sql")
local connect = require("hecate.mysql.connect").connect

--- The MySQL and MariaDB driver: a factory of connections, the `hecate.sql.Driver` that `sql.Pool` takes.
---@class hecate.mysql.Driver
---@overload fun(defaults?: hecate.mysql.ConnectOptions): hecate.mysql.Driver
local Driver = core.class("Driver", nil, { implements = { sql.Driver } })

--- Creates the driver; `defaults` are options every connection gets (those of the target win).
---@param defaults? hecate.mysql.ConnectOptions
function Driver:init(defaults) self._defaults = defaults or {} end

--- Opens a connection (*suspends*): `target` is a URL or an options table (`mysql.connect`).
---@async
---@param target string|hecate.mysql.ConnectOptions
---@return hecate.mysql.Connection
function Driver:connect(target) return connect(target, nil, self._defaults) end

--- What the driver reports before any connection: the `mysql` dialect without `RETURNING`. The descriptor of a connection
--- reports `mariadb` and the real version for a MariaDB server.
---@return { dialect: string, version: string|nil, capabilities: table }
function Driver:descriptor()
  return { dialect = "mysql", capabilities = { returning = false, prepared_statements = true, savepoints = true } }
end

return core.finalise(Driver)
