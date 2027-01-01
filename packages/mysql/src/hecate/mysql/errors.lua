-- Error classes of hecate.mysql. The database errors are those of `hecate.sql`; this package adds the conditions only a MySQL
-- or MariaDB session has, and maps the server's error codes (MySQL reference, "Server Error Message Reference") onto the shared
-- hierarchy. MySQL reports one SQLSTATE (`23000`) for every integrity violation, so the class and the kind come from the code.
global <const> require, type, tostring, ipairs

local core = require("hecate.core")
local sql = require("hecate.sql")

--- The login failed or cannot be attempted: the server refused the credentials (codes 1045, 1698), asked for a method that is not
--- supported, or a full `caching_sha2_password` login was needed on a connection without TLS (OQ-186). `context.reason` is the
--- stable identifier: `unsupported_method`, `rsa_unsupported`, `rejected`. The message and the context never hold the password or any value derived from it.
---@class hecate.mysql.AuthenticationError : hecate.sql.ConnectionError
---@field context { reason?: string, method?: string, sqlstate?: string, native_code?: integer, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.mysql.AuthenticationError
local AuthenticationError = core.error_class("AuthenticationError", "hecate.mysql.AuthenticationError",
  sql.ConnectionError)

--- The exchange with the server broke the protocol, a value could not be read, or a result exceeded `max_rows`
--- (`context.reason = "max_rows"`). The connection is closed. It is a `hecate.core.ProtocolError`.
---@class hecate.mysql.ProtocolViolationError : hecate.core.ProtocolError
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.mysql.ProtocolViolationError
local ProtocolViolationError = core.error_class("ProtocolViolationError", "hecate.mysql.ProtocolViolationError",
  core.ProtocolError)

--- Integrity violations by server error code.
---@type table<integer, string>
local INTEGRITY_KINDS = {
  [1062] = "unique", [1586] = "unique", [1169] = "unique",
  [1216] = "foreign_key", [1217] = "foreign_key", [1451] = "foreign_key", [1452] = "foreign_key",
  [1048] = "not_null", [1263] = "not_null", [1364] = "not_null",
  [3819] = "check", [4025] = "check",
}

-- Codes whose server message quotes the offending value (`Duplicate entry 'ada@example.org' for key ...`): the message of the
-- error carries the condition name instead (OQ-111).
local VALUE_QUOTING = {
  [1062] = "duplicate entry", [1264] = "out of range value", [1265] = "data truncated", [1292] = "truncated incorrect value",
  [1366] = "incorrect value", [1406] = "data too long", [1411] = "incorrect value for function",
  [1525] = "incorrect value", [1690] = "value out of range", [1586] = "duplicate entry",
  [1105] = "unknown error", [1231] = "wrong value for variable", [1298] = "unknown time zone",
  [1300] = "invalid character string", [1367] = "illegal value", [1526] = "no partition for value",
  [1918] = "illegal value", [1761] = "duplicate entry", [1762] = "duplicate entry", [1916] = "data overflow",
  [1917] = "data truncated", [3616] = "longitude out of range", [3617] = "latitude out of range",
}

local LOGIN_REJECTED = { [1045] = true, [1698] = true }
local CONNECTION_REFUSED = { [1040] = true, [1129] = true, [1130] = true, [1135] = true }
local DEADLOCK = 1213

--- The longest server-provided text kept in a message.
local MAX_TEXT = 512

--- Text from the server made safe to show: control characters are removed and the length is capped at `MAX_TEXT` bytes.
---@param text any
---@return string
local function clean(text)
  return (tostring(text):gsub("%c", ""):sub(1, MAX_TEXT))
end

--- An error as the server reports it.
---@class hecate.mysql.ServerError
---@field code integer
---@field sqlstate? string  absent with servers that do not send it
---@field message string

--- Builds the `hecate.sql` error of a server error: the class comes from the SQLSTATE (`sql.error_from_sqlstate`) refined by the
--- server code (deadlock, the kinds of integrity violation). Rejected credentials are an `AuthenticationError`; refusals before the
--- session exists (too many connections, host not allowed) are a `sql.ConnectionError`. The message of an error that quotes a
--- value names the condition only (OQ-111); `context.sqlstate` and `context.native_code` are always set.
---@param packet hecate.mysql.ServerError
---@return hecate.sql.DatabaseError
local function from_err(packet)
  local code, sqlstate = packet.code, packet.sqlstate
  local message = VALUE_QUOTING[code] and ("data exception: " .. VALUE_QUOTING[code]) or clean(packet.message or "the server reported an error")
  local text = "mysql: " .. message .. " (error " .. tostring(code) .. (sqlstate and (", SQLSTATE " .. sqlstate) or "") .. ")"
  if LOGIN_REJECTED[code] then
    return AuthenticationError({ message = text, context = { reason = "rejected", sqlstate = sqlstate, native_code = code } })
  end
  if CONNECTION_REFUSED[code] then
    return sql.ConnectionError({ message = text, context = { sqlstate = sqlstate, native_code = code } })
  end
  if code == DEADLOCK then
    return sql.DeadlockDetectedError({ message = text, context = { sqlstate = sqlstate, native_code = code } })
  end
  local err = sql.error_from_sqlstate(sqlstate, { message = text, native_code = code })
  if INTEGRITY_KINDS[code] and core.is_instance_of(err, sql.DatabaseError) and not core.is_instance_of(err, sql.IntegrityViolationError) then
    err = sql.IntegrityViolationError({ message = text, context = { sqlstate = sqlstate, native_code = code } })
  end
  if core.is_instance_of(err, sql.IntegrityViolationError) then err.context.kind = INTEGRITY_KINDS[code] end
  return err
end

-- Server errors after which the server closes the session: shutdown, connection killed (MariaDB), idle timeout.
local SESSION_ENDED = { [1053] = true, [1927] = true, [4031] = true }

--- The error of a failure as the native module reports it (`native/README.md`). The module never gives a parameter or row
--- value or the password, and `from_err` replaces the server messages that quote a value (OQ-111).
---@param failure { kind: string, message?: string, reason?: string, number?: integer, sqlstate?: string }
---@param where? { host?: string, port?: integer }  added to the context of a connection failure
---@return hecate.core.Error
local function of(failure, where)
  local kind = failure.kind
  if kind == "server" then
    return from_err({ code = failure.number, sqlstate = failure.sqlstate, message = failure.message or "" })
  end
  local message = "mysql: " .. clean(failure.message or "the operation failed")
  if kind == "auth" then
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
---@param failure { kind: string, number?: integer }
---@return boolean
local function fatal(failure)
  local kind = failure.kind
  return kind == "closed" or kind == "protocol" or kind == "connect" or kind == "tls" or SESSION_ENDED[failure.number] == true
end

return { clean = clean, of = of, fatal = fatal, from_err = from_err, AuthenticationError = AuthenticationError,
  ProtocolViolationError = ProtocolViolationError }
