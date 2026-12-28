-- Error classes of hecate.postgresql. The database errors are those of `hecate.sql` (`error_from_sqlstate`); this
-- package adds the conditions only a PostgreSQL session has.
global <const> require, type, tostring, pairs, ipairs, math, tonumber

local core = require("hecate.core")
local Notice = require("hecate.postgresql.events").Notice
local sql = require("hecate.sql")

--- The login failed or cannot be attempted: the server refused the credentials (SQLSTATE class `28`), asked for a method this
--- driver does not support (`md5`, GSSAPI, SSPI: OQ-45), or the exchange did not verify (the server signature of SCRAM
--- did not match). `context.reason` is the stable identifier: `unsupported_method`, `cleartext_refused`,
--- `missing_crypto_library`, `scram_failed`, `server_not_verified`, `rejected`, `password_required` (the server asks for a password and
--- none was given). The message and the context never hold the
--- password or any value derived from it.
---@class hecate.postgresql.AuthenticationError : hecate.sql.ConnectionError
---@field context { reason?: string, method?: string, sqlstate?: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.postgresql.AuthenticationError
local AuthenticationError = core.error_class("AuthenticationError", "hecate.postgresql.AuthenticationError",
  sql.ConnectionError)

--- The server sent bytes that are not a valid message of protocol v3, or a message that cannot occur in the state of
--- the session. The connection is closed. It is a `hecate.core.ProtocolError`. `context.reason` may be `bad_ssl_answer` (the answer to
--- the TLS request is neither `S` nor `N`). A `hecate.sql.ConnectionError` has `context.reason` `tls_unsupported` (TLS was required
--- and the server answered `N`) or `client_encoding` (the server did not accept UTF8).
---@class hecate.postgresql.ProtocolViolationError : hecate.core.ProtocolError
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.postgresql.ProtocolViolationError
local ProtocolViolationError = core.error_class("ProtocolViolationError", "hecate.postgresql.ProtocolViolationError",
  core.ProtocolError)

-- Conditions of class 22 (data exception) whose server message quotes the offending value (`invalid input syntax for
-- type integer: "abc"`): the message of the error carries the condition name instead (OQ-111).
local DATA_EXCEPTIONS = {
  ["22001"] = "string data right truncation", ["22003"] = "numeric value out of range",
  ["22007"] = "invalid datetime format", ["22008"] = "datetime field overflow", ["22012"] = "division by zero",
  ["22021"] = "character not in repertoire", ["22023"] = "invalid parameter value",
  ["22P02"] = "invalid text representation", ["22P03"] = "invalid binary representation",
  ["22P05"] = "untranslatable character",
}

--- The longest server-provided text kept in a message or hint.
local MAX_TEXT = 512

--- Text from the server made safe to show: control characters (terminal escapes, line breaks, NUL) are removed and the length
--- is capped at `MAX_TEXT` bytes.
---@param text any
---@return string
local function clean(text)
  return (tostring(text):gsub("%c", ""):sub(1, MAX_TEXT))
end

--- The structured fields of a server error that are safe to keep (no DETAIL, WHERE or internal query: they quote rows).
---@type string[]
local SAFE_FIELDS = { "severity", "schema", "table", "column", "datatype", "constraint" }

--- Builds the `hecate.sql` error of an `ErrorResponse` (`fields` as decoded by `hecate.postgresql.messages`): the class comes
--- from the SQLSTATE (`sql.error_from_sqlstate`), the SQLSTATE is `context.sqlstate` and `native_code`. The message is the
--- server's primary message, except for data exceptions (class `22`), whose message names the condition only. The DETAIL, the
--- CONTEXT (`where`) and the internal query of the response are dropped, because they quote the row or the value that failed:
--- the message and the context never hold row data or a parameter value (OQ-111). A failed login (class `28`) is an
--- `AuthenticationError`.
---@param fields table<string, string>
---@return hecate.sql.DatabaseError
local function from_response(fields)
  local sqlstate = fields.sqlstate
  local message = clean(fields.message or "the server reported an error")
  if sqlstate and sqlstate:sub(1, 2) == "22" then
    message = "data exception: " .. (DATA_EXCEPTIONS[sqlstate] or "see the SQLSTATE")
  end
  local context = {}
  for _, name in ipairs(SAFE_FIELDS) do context[name] = fields[name] end
  context.position = fields.position and math.tointeger(tonumber(fields.position)) or nil
  if not (sqlstate and sqlstate:sub(1, 2) == "22") then context.hint = fields.hint and clean(fields.hint) or nil end
  if sqlstate and sqlstate:sub(1, 2) == "28" then
    context.reason, context.sqlstate = "rejected", sqlstate
    return AuthenticationError({ message = "postgresql: " .. message, context = context })
  end
  return sql.error_from_sqlstate(sqlstate, { message = "postgresql: " .. message .. (sqlstate and (" (SQLSTATE " .. sqlstate .. ")") or ""),
    native_code = sqlstate, context = context })
end

--- The safe view of a `NoticeResponse` for the `on_notice` callback: `severity`, `sqlstate`, `message` (as for errors, a data
--- exception names its condition only) and `hint`; never the DETAIL or the CONTEXT.
---@param fields table<string, string>
---@return hecate.postgresql.Notice
local function notice_of(fields)
  local sqlstate = fields.sqlstate
  local data = sqlstate and sqlstate:sub(1, 2) == "22"
  return Notice({ severity = fields.severity, sqlstate = sqlstate,
    message = data and ("data exception: " .. (DATA_EXCEPTIONS[sqlstate] or "see the SQLSTATE")) or clean(fields.message or ""),
    hint = (not data) and fields.hint and clean(fields.hint) or nil })
end

return { clean = clean, notice_of = notice_of, AuthenticationError = AuthenticationError, ProtocolViolationError = ProtocolViolationError,
  from_response = from_response }
