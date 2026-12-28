-- Error classes of hecate.postgresql, and the mapping of the failures the native module reports. The database errors are
-- those of `hecate.sql` (`error_from_sqlstate`); this package adds the conditions only a PostgreSQL session has.
global <const> require, type, tostring

local core = require("hecate.core")
local sql = require("hecate.sql")

--- The login failed or cannot be attempted: the server refused the credentials (SQLSTATE class `28`) or asked for a
--- method that is not supported (Kerberos, GSSAPI, SSPI: OQ-45). `context.reason` is the stable identifier (`rejected`
--- unless the native module names another). The message and the context never hold the password or any value derived
--- from it.
---@class hecate.postgresql.AuthenticationError : hecate.sql.ConnectionError
---@field context { reason?: string, sqlstate?: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.postgresql.AuthenticationError
local AuthenticationError = core.error_class("AuthenticationError", "hecate.postgresql.AuthenticationError",
  sql.ConnectionError)

--- The exchange with the server broke the protocol, or a result exceeded `max_rows` (`context.reason = "max_rows"`).
--- The connection is closed. It is a `hecate.core.ProtocolError`.
---@class hecate.postgresql.ProtocolViolationError : hecate.core.ProtocolError
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.postgresql.ProtocolViolationError
local ProtocolViolationError = core.error_class("ProtocolViolationError", "hecate.postgresql.ProtocolViolationError",
  core.ProtocolError)

--- Text from the server made safe to show: control characters (terminal escapes, line breaks, NUL) are removed and the
--- length is capped.
---@param text any
---@return string
local function clean(text)
  return (tostring(text):gsub("%c", ""):sub(1, 512))
end

--- The `hecate.sql` (or core) error of a failure as the native module reports it (`native/README.md`). The module never
--- gives DETAIL, CONTEXT, a parameter or row value or the password (OQ-111).
---@param failure { kind: string, message?: string, reason?: string, sqlstate?: string, severity?: string, hint?: string, constraint?: string, table?: string, column?: string, schema?: string, position?: integer }
---@param where? { host?: string, port?: integer }  added to the context of a connection failure
---@return hecate.core.Error
local function of(failure, where)
  local kind, sqlstate = failure.kind, failure.sqlstate
  local message = "postgresql: " .. clean(failure.message or "the operation failed")
  if kind == "server" or (kind == "auth" and sqlstate) then
    local context = { severity = failure.severity, schema = failure.schema, table = failure.table,
      column = failure.column, constraint = failure.constraint, position = failure.position,
      hint = failure.hint and clean(failure.hint) or nil }
    if kind == "auth" or sqlstate and sqlstate:sub(1, 2) == "28" then
      context.reason, context.sqlstate = failure.reason or "rejected", sqlstate
      return AuthenticationError({ message = message, context = context })
    end
    return sql.error_from_sqlstate(sqlstate, { message = message .. (sqlstate and (" (SQLSTATE " .. sqlstate .. ")") or ""),
      native_code = sqlstate, context = context })
  elseif kind == "auth" then
    return AuthenticationError({ message = message, context = { reason = failure.reason or "rejected" } })
  elseif kind == "argument" then
    return core.ArgumentError({ message = message, context = { reason = failure.reason } })
  elseif kind == "connect" or kind == "tls" or kind == "closed" then
    local context = { reason = failure.reason or (kind == "connect" and "unreachable" or kind) }
    if where then context.host, context.port = where.host, where.port end
    return sql.ConnectionError({ message = message, context = context })
  end
  return ProtocolViolationError({ message = message, context = { reason = failure.reason } })
end

--- Whether the session cannot be used after `failure`.
---@param failure { kind: string, severity?: string }
---@return boolean
local function fatal(failure)
  local kind = failure.kind
  return kind == "closed" or kind == "protocol" or kind == "connect" or kind == "tls"
    or failure.severity == "FATAL" or failure.severity == "PANIC"
end

return { clean = clean, of = of, fatal = fatal, AuthenticationError = AuthenticationError,
  ProtocolViolationError = ProtocolViolationError }
