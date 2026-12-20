-- hecate.mysql: a MySQL and MariaDB driver written in Lua over the client/server protocol (ADR 0014).
global <const> require

local errors = require("hecate.mysql.errors")
local Connection = require("hecate.mysql.connection")
local packet = require("hecate.mysql.packet")

--- The MySQL and MariaDB driver.
---@class hecate.mysql
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Connection hecate.mysql.Connection
---@field Channel hecate.mysql.Channel
---@field AuthenticationError hecate.mysql.AuthenticationError
---@field ProtocolViolationError hecate.mysql.ProtocolViolationError
local mysql = {
  version = "0.1.0",
  Connection = Connection,
  Channel = packet.Channel,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  AuthenticationError = errors.AuthenticationError,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  ProtocolViolationError = errors.ProtocolViolationError,
}

return mysql
