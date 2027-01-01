-- The `hecate.sql.Driver` of SQLite.
global <const> require

local core = require("hecate.core")
local sql = require("hecate.sql")
local connect = require("hecate.sqlite.connect").connect

--- The SQLite driver: a factory of connections, the `hecate.sql.Driver` that `sql.Pool` takes.
---@class hecate.sqlite.Driver : hecate.sql.Driver
---@overload fun(defaults?: hecate.sqlite.ConnectOptions): hecate.sqlite.Driver
local Driver = core.class("Driver", nil, { implements = { sql.Driver } })

--- Creates the driver; `defaults` are options every connection gets (those of the target win).
--- Complexity: time O(1), space O(1)
---@param defaults? hecate.sqlite.ConnectOptions
function Driver:init(defaults) self._defaults = defaults or {} end

--- Opens a database (*suspends*): `target` is a URL or an options table (`sqlite.connect`).
--- Complexity: time O(n), space O(n)
--- n length of the target and number of options
---@async
---@param target string|hecate.sqlite.ConnectOptions
---@return hecate.sqlite.Connection
function Driver:connect(target) return connect(target, nil, self._defaults) end

--- What the driver reports before any connection; the descriptor of a connection adds the version of the library.
--- Complexity: time O(1), space O(1)
---@return { dialect: string, version: string|nil, capabilities: table }
function Driver:descriptor()
  return { dialect = "sqlite", capabilities = { savepoints = true } }
end

return core.finalise(Driver)
