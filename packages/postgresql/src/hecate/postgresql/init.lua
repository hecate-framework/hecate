-- hecate.postgresql: a PostgreSQL driver written in Lua over the frontend/backend protocol v3 (ADR 0014).
global <const> require

local errors = require("hecate.postgresql.errors")
local Connection = require("hecate.postgresql.connection")
local connect = require("hecate.postgresql.connect")
local Driver = require("hecate.postgresql.driver")
local codecs = require("hecate.postgresql.codecs")

--- The PostgreSQL driver.
---@class hecate.postgresql
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Connection hecate.postgresql.Connection
---@field Driver hecate.postgresql.Driver
---@field codecs hecate.postgresql.codecs
---@field AuthenticationError hecate.postgresql.AuthenticationError
---@field ProtocolViolationError hecate.postgresql.ProtocolViolationError
local postgresql = {
  version = "0.1.0",
  Connection = Connection,
  Driver = Driver,
  codecs = codecs,
  parse_url = connect.parse_url,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  AuthenticationError = errors.AuthenticationError,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  ProtocolViolationError = errors.ProtocolViolationError,
}

postgresql.connect = connect.connect

return postgresql
