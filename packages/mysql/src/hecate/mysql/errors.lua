-- Error classes of hecate.mysql. The database errors are those of `hecate.sql`; this package adds the conditions only a MySQL
-- or MariaDB session has, and maps the server's error codes (MySQL reference, "Server Error Message Reference") onto the shared
-- hierarchy. MySQL reports one SQLSTATE (`23000`) for every integrity violation, so the class and the kind come from the code.
global <const> require, type, tostring, ipairs

local core = require("hecate.core")
local sql = require("hecate.sql")

--- The login failed or cannot be attempted: the server refused the credentials (codes 1045, 1698), asked for a method this driver
--- does not support (`mysql_native_password` needs SHA-1, OQ-45), or the RSA public-key exchange of `caching_sha2_password` would be
--- needed. `context.reason` is the stable identifier: `unsupported_method`, `rsa_unsupported`, `missing_crypto_library`,
--- `rejected`. The message and the context never hold the password or any value derived from it.
---@class hecate.mysql.AuthenticationError : hecate.sql.ConnectionError
---@field context { reason?: string, method?: string, sqlstate?: string, native_code?: integer, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.mysql.AuthenticationError
local AuthenticationError = core.error_class("AuthenticationError", "hecate.mysql.AuthenticationError",
  sql.ConnectionError)

--- The server sent bytes that are not a valid packet of the MySQL protocol, or a packet that cannot occur in the state of the
--- session. The connection is closed. `context.reason` is one of `bad_sequence`, `truncated`, `packet_too_large`,
--- `bad_handshake`, `unsupported_server`, `unexpected_packet`, `plaintext_after_tls_request`.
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

--- An `ERR_Packet` as decoded by `hecate.mysql.messages.parse_err`.
---@class hecate.mysql.ErrPacket
---@field code integer
---@field sqlstate? string  absent before the handshake and with servers that do not send it
---@field message string

--- Builds the `hecate.sql` error of an `ERR_Packet`: the class comes from the SQLSTATE (`sql.error_from_sqlstate`) refined by the
--- server code (deadlock, the kinds of integrity violation). Rejected credentials are an `AuthenticationError`; refusals before the
--- session exists (too many connections, host not allowed) are a `sql.ConnectionError`. The message of an error that quotes a
--- value names the condition only (OQ-111); `context.sqlstate` and `context.native_code` are always set.
---@param packet hecate.mysql.ErrPacket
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

return { clean = clean, AuthenticationError = AuthenticationError, ProtocolViolationError = ProtocolViolationError,
  from_err = from_err }
