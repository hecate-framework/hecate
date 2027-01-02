-- hecate.mysql: the MySQL and MariaDB driver, `hecate.sql` over the Rust library sqlx (ADR 0037).
global <const> require

local errors = require("hecate.mysql.errors")
local Connection = require("hecate.mysql.connection")
local connect = require("hecate.mysql.connect")
local Driver = require("hecate.mysql.driver")
local codecs = require("hecate.mysql.codecs")

--- The MySQL and MariaDB driver.
---@class hecate.mysql
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Connection hecate.mysql.Connection
---@field Driver hecate.mysql.Driver
---@field Statement hecate.mysql.Statement
---@field codecs hecate.mysql.codecs
--- Opens a session and returns the connection (`@async`), see `hecate.mysql.connect`.
--- Complexity: time O(n), space O(n)
--- n total size of the target and the options
---@field connect fun(target: string|hecate.mysql.ConnectOptions, overrides?: hecate.mysql.ConnectOptions, defaults?: hecate.mysql.ConnectOptions): hecate.mysql.Connection
--- Reads a connection URL into connect options.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@field parse_url fun(url: string): hecate.mysql.ConnectOptions
---@field AuthenticationError hecate.mysql.AuthenticationError
---@field ProtocolViolationError hecate.mysql.ProtocolViolationError
local mysql = {
  version = "0.2.0rc1",
  Connection = Connection,
  Driver = Driver,
  Statement = Connection.Statement,
  codecs = codecs,
  parse_url = connect.parse_url,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  AuthenticationError = errors.AuthenticationError,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  ProtocolViolationError = errors.ProtocolViolationError,
}

mysql.connect = connect.connect

return mysql
