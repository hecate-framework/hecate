-- hecate.sqlite: the SQLite driver, `hecate.sql` over the Rust library rusqlite (ADR 0037, OQ-182).
global <const> require

local errors = require("hecate.sqlite.errors")
local Connection = require("hecate.sqlite.connection")
local connect = require("hecate.sqlite.connect")
local Driver = require("hecate.sqlite.driver")

--- The SQLite driver.
---@class hecate.sqlite
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Connection hecate.sqlite.Connection
---@field Driver hecate.sqlite.Driver
---@field Statement hecate.sqlite.Statement
--- Opens a session and returns the connection (`@async`), see `hecate.sqlite.connect`.
--- Complexity: time O(n), space O(n)
--- n length of the target and number of options
---@field connect fun(target: string|hecate.sqlite.ConnectOptions, overrides?: hecate.sqlite.ConnectOptions, defaults?: hecate.sqlite.ConnectOptions): hecate.sqlite.Connection
--- A driver ready to connect.
--- Complexity: time O(1), space O(1)
---@field driver fun(defaults?: hecate.sqlite.ConnectOptions): hecate.sqlite.Driver
--- Reads a connection URL into connect options.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@field parse_url fun(url: string): hecate.sqlite.ConnectOptions
--- The SQLSTATE of an extended result code.
--- Complexity: time O(n), space O(1)
--- n length of the message
---@field sqlstate_of fun(code: integer, message: string): string|nil
local sqlite = {
  version = "0.2.0rc1",
  Connection = Connection,
  Driver = Driver,
  Statement = Connection.Statement,
  parse_url = connect.parse_url,
  connect = connect.connect,
  sqlstate_of = errors.sqlstate_of,
  --- A driver ready to connect.
  --- Complexity: time O(1), space O(1)
  ---@param defaults? hecate.sqlite.ConnectOptions
  ---@return hecate.sqlite.Driver
  driver = function(defaults) return Driver(defaults) end,
}

return sqlite
