-- Error classes of hecate.mongodb. The roots live in `core`; this package subclasses only for conditions
-- callers handle differently.
global <const> require

local core = require("hecate.core")

--- A command that the server refused. `context.code` and `context.code_name` are the stable parts a caller tests;
--- `context.command` is the name of the command. The message is the text of the server, which may repeat values of
--- the command: log the context, not the message.
---@class hecate.mongodb.CommandError : hecate.core.DatabaseError
---@field context { code?: integer, code_name?: string, command: string, index?: integer, count?: integer }
--- `index` (from 1) and `count` say which document of a write was refused and how many were written.
local CommandError = core.error_class("CommandError", "hecate.mongodb.CommandError", core.DatabaseError)

--- No connection of the pool of a client became free within `acquire_timeout`.
---@class hecate.mongodb.PoolTimeoutError : hecate.core.DatabaseError
local PoolTimeoutError = core.error_class("PoolTimeoutError", "hecate.mongodb.PoolTimeoutError", core.DatabaseError)

return {
  CommandError = CommandError,
  PoolTimeoutError = PoolTimeoutError,
}
