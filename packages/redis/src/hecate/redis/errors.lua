-- Error classes of hecate.redis. The roots live in `core`; this package subclasses only for conditions
-- callers handle differently.
global <const> require

local core = require("hecate.core")

--- An error reply of the server (`-ERR ...`, `-WRONGTYPE ...`, a RESP3 blob error). `context.kind` is the first
--- word of the message (`ERR`, `WRONGTYPE`, `NOAUTH`, `NOSCRIPT`, ...), the stable part a caller tests.
---@class hecate.redis.RedisError : hecate.core.DatabaseError
---@field context { kind: string, command?: string }
local RedisError = core.error_class("RedisError", "hecate.redis.RedisError", core.DatabaseError)

--- Raised when a command of a transaction (`MULTI` ... `EXEC`) was refused or the transaction was aborted
--- (`EXEC` answered with a null: a watched key changed).
---@class hecate.redis.TransactionAbortedError : hecate.core.Error
local TransactionAbortedError = core.error_class("TransactionAbortedError", "hecate.redis.TransactionAbortedError")

return {
  RedisError = RedisError,
  TransactionAbortedError = TransactionAbortedError,
}
