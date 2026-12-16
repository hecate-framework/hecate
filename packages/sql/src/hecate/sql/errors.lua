-- Error classes of hecate.sql (ADR 0018: one hierarchy).
global <const> require, type, tostring, pairs

local core = require("hecate.core")

--- The root of the failures of the database layer: callers that do not care which one failed catch this class.
--- `context.sqlstate` is the five-character SQLSTATE (ISO/IEC 9075) when the server gave one and `context.native_code`
--- the code of the driver's own protocol.
---@class hecate.sql.DatabaseError : hecate.core.Error
---@field context { sqlstate?: string, native_code?: any, [string]: any }
local DatabaseError = core.error_class("DatabaseError", "hecate.sql.DatabaseError")

--- The connection could not be opened, was lost or was refused (SQLSTATE class `08`).
---@class hecate.sql.ConnectionError : hecate.sql.DatabaseError
local ConnectionError = core.error_class("ConnectionError", "hecate.sql.ConnectionError", DatabaseError)

--- A constraint was violated (SQLSTATE class `23`). `context.kind` is `unique`, `foreign_key`, `not_null` or `check`
--- when the SQLSTATE says which one.
---@class hecate.sql.IntegrityViolationError : hecate.sql.DatabaseError
---@field context { kind?: string, sqlstate?: string, native_code?: any }
local IntegrityViolationError = core.error_class("IntegrityViolationError", "hecate.sql.IntegrityViolationError",
  DatabaseError)

--- The transaction could not be serialised with the others (SQLSTATE `40001`); retrying it is the usual answer.
---@class hecate.sql.SerializationFailureError : hecate.sql.DatabaseError
local SerializationFailureError = core.error_class("SerializationFailureError",
  "hecate.sql.SerializationFailureError", DatabaseError)

--- The server aborted the transaction to break a deadlock (SQLSTATE `40P01`, `40001` on some servers); retry it.
---@class hecate.sql.DeadlockDetectedError : hecate.sql.DatabaseError
local DeadlockDetectedError = core.error_class("DeadlockDetectedError", "hecate.sql.DeadlockDetectedError",
  DatabaseError)

--- The statement is not valid SQL for the server, or names something that does not exist (SQLSTATE class `42`).
---@class hecate.sql.SyntaxError : hecate.sql.DatabaseError
local SyntaxError = core.error_class("SyntaxError", "hecate.sql.SyntaxError", DatabaseError)

--- No connection of the pool became available before the acquisition deadline.
---@class hecate.sql.PoolTimeoutError : hecate.sql.DatabaseError
local PoolTimeoutError = core.error_class("PoolTimeoutError", "hecate.sql.PoolTimeoutError", DatabaseError)

--- A transaction was used wrongly: it is finished, or a savepoint does not exist.
---@class hecate.sql.TransactionError : hecate.sql.DatabaseError
local TransactionError = core.error_class("TransactionError", "hecate.sql.TransactionError", DatabaseError)

--- A connection URL is malformed. The message and the context never contain the password.
---@class hecate.sql.InvalidUrlError : hecate.sql.DatabaseError
---@field context { url?: string, reason?: string }
local InvalidUrlError = core.error_class("InvalidUrlError", "hecate.sql.InvalidUrlError", DatabaseError)

--- An expression tree that a translator cannot write as SQL for its dialect: a statement that is incomplete or unrestricted,
--- a clause out of the order SQL allows (rename the inner query to make a derived table), a node the dialect lacks.
--- It is a programmer error (an `ArgumentError`), raised before anything is sent. `context.reason` is the stable
--- identifier (`unrestricted_statement`, `incomplete_insert`, `unsupported_shape`, `unsupported_dialect`,
--- `invalid_text`, `placeholder_mismatch`, `misplaced_rename`; `unsupported_feature` for a construct the dialect lacks,
--- `unsupported_capability` for one that the server version or capabilities reported by the driver do not allow (`RETURNING`),
--- `ordering_required` for SQL Server paging without `ORDER BY`), `context.dialect` the dialect.
---@class hecate.sql.TranslationError : hecate.core.ArgumentError
---@field context { reason: string, dialect?: string, [string]: any }
---@overload fun(message: string, extra?: hecate.core.ErrorFields): hecate.sql.TranslationError
local TranslationError = core.error_class("TranslationError", "hecate.sql.TranslationError", core.ArgumentError)

local INTEGRITY_KINDS = { ["23505"] = "unique", ["23503"] = "foreign_key", ["23502"] = "not_null", ["23514"] = "check" }

--- The fields a driver gives to `error_from_sqlstate`.
---@class hecate.sql.NativeErrorFields
---@field message? string
---@field native_code? any  the code of the driver's own protocol
---@field cause? any
---@field context? table  further structured data (never row values or parameters: OQ-111)

--- Builds the error class that stands for a SQLSTATE: the shared mapping every driver uses, so that
--- `catch IntegrityViolationError` means the same on every database. An unknown or missing SQLSTATE gives a plain
--- `DatabaseError`.
---@param sqlstate string|nil  the five-character SQLSTATE
---@param fields? hecate.sql.NativeErrorFields
---@return hecate.sql.DatabaseError
local function error_from_sqlstate(sqlstate, fields)
  fields = fields or {}
  local class, kind = DatabaseError, nil
  if type(sqlstate) == "string" then
    local prefix = sqlstate:sub(1, 2)
    if prefix == "23" then
      class, kind = IntegrityViolationError, INTEGRITY_KINDS[sqlstate]
    elseif sqlstate == "40001" then
      class = SerializationFailureError
    elseif sqlstate == "40P01" then
      class = DeadlockDetectedError
    elseif prefix == "42" then
      class = SyntaxError
    elseif prefix == "08" then
      class = ConnectionError
    end
  end
  local context = {}
  for key, value in pairs(fields.context or {}) do context[key] = value end
  context.sqlstate, context.native_code, context.kind = sqlstate, fields.native_code, kind
  return class({ message = fields.message or tostring(sqlstate or "database error"), cause = fields.cause,
    context = context })
end

return {
  DatabaseError = DatabaseError,
  ConnectionError = ConnectionError,
  IntegrityViolationError = IntegrityViolationError,
  SerializationFailureError = SerializationFailureError,
  DeadlockDetectedError = DeadlockDetectedError,
  SyntaxError = SyntaxError,
  PoolTimeoutError = PoolTimeoutError,
  TransactionError = TransactionError,
  InvalidUrlError = InvalidUrlError,
  TranslationError = TranslationError,
  error_from_sqlstate = error_from_sqlstate,
}
