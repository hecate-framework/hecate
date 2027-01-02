-- hecate.postgresql: the PostgreSQL driver, `hecate.sql` over the Rust library tokio-postgres (ADR 0037).
global <const> require

local errors = require("hecate.postgresql.errors")
local Connection = require("hecate.postgresql.connection")
local connect = require("hecate.postgresql.connect")
local Driver = require("hecate.postgresql.driver")
local codecs = require("hecate.postgresql.codecs")
local events = require("hecate.postgresql.events")

--- The PostgreSQL driver.
---@class hecate.postgresql
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Connection hecate.postgresql.Connection
---@field Driver hecate.postgresql.Driver
---@field codecs hecate.postgresql.codecs
--- Opens a session and returns the connection (`@async`), see `hecate.postgresql.connect`.
--- Complexity: time O(n), space O(n)
--- n size of the target and the options
---@field connect fun(target: string|hecate.postgresql.ConnectOptions, overrides?: hecate.postgresql.ConnectOptions, defaults?: hecate.postgresql.ConnectOptions): hecate.postgresql.Connection
--- Reads a connection URL into connect options.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@field parse_url fun(url: string): hecate.postgresql.ConnectOptions
---@field Notification hecate.postgresql.Notification
---@field Notice hecate.postgresql.Notice
---@field Statement hecate.postgresql.Statement
---@field Pipeline hecate.postgresql.Pipeline
---@field AuthenticationError hecate.postgresql.AuthenticationError
---@field ProtocolViolationError hecate.postgresql.ProtocolViolationError
local postgresql = {
  version = "0.2.0rc1",
  Connection = Connection,
  Driver = Driver,
  codecs = codecs,
  Notification = events.Notification,
  Notice = events.Notice,
  Statement = Connection.Statement,
  Pipeline = Connection.Pipeline,
  parse_url = connect.parse_url,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  AuthenticationError = errors.AuthenticationError,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  ProtocolViolationError = errors.ProtocolViolationError,
}

postgresql.connect = connect.connect

return postgresql
