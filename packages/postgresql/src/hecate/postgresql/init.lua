-- hecate.postgresql: a PostgreSQL driver written in Lua over the frontend/backend protocol v3 (ADR 0014).
global <const> require

local errors = require("hecate.postgresql.errors")
local Connection = require("hecate.postgresql.connection")

--- The PostgreSQL driver.
---@class hecate.postgresql
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field Connection hecate.postgresql.Connection
---@field AuthenticationError hecate.postgresql.AuthenticationError
---@field ProtocolViolationError hecate.postgresql.ProtocolViolationError
local postgresql = {
  version = "0.1.0",
  Connection = Connection,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  AuthenticationError = errors.AuthenticationError,
  ---@diagnostic disable-next-line: assign-type-mismatch  -- error class exported as its class
  ProtocolViolationError = errors.ProtocolViolationError,
}

return postgresql
