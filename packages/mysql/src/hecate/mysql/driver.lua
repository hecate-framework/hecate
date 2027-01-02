-- The `hecate.sql.Driver` of MySQL and MariaDB.
global <const> require

local core = require("hecate.core")
local sql = require("hecate.sql")
local connect = require("hecate.mysql.connect").connect

--- The MySQL and MariaDB driver: a factory of connections, the `hecate.sql.Driver` that `sql.Pool` takes.
---@class hecate.mysql.Driver
---@overload fun(defaults?: hecate.mysql.ConnectOptions): hecate.mysql.Driver
local Driver = core.class("Driver", nil, { implements = { sql.Driver } })

-- The default options of each driver. They may hold the password and the TLS key, so they are not fields of the object:
-- a driver that is logged or serialised must not show them (CWE-532).
local defaults_of = core.weak_table("k")

--- Creates the driver; `defaults` are options every connection gets (those of the target win).
--- Complexity: time O(1), space O(1)
---@param defaults? hecate.mysql.ConnectOptions
function Driver:init(defaults) defaults_of[self] = defaults end

--- Opens a connection (*suspends*): `target` is a URL or an options table (`mysql.connect`).
--- Complexity: time O(n), space O(n)
--- n total size of the target and the options
---@async
---@param target string|hecate.mysql.ConnectOptions
---@return hecate.mysql.Connection
function Driver:connect(target) return connect(target, nil, defaults_of[self]) end

--- What the driver reports before any connection: the `mysql` dialect without `RETURNING`. The descriptor of a connection
--- reports `mariadb` and the real version for a MariaDB server.
--- Complexity: time O(1), space O(1)
---@return { dialect: string, version: string|nil, capabilities: table }
function Driver:descriptor()
  return { dialect = "mysql", capabilities = { returning = false, prepared_statements = true, savepoints = true } }
end

return core.finalise(Driver)
