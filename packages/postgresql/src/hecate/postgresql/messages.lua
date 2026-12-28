-- The messages of the PostgreSQL frontend/backend protocol, version 3.0 (PostgreSQL documentation, "Frontend/Backend
-- Protocol", sections "Message Formats" and "Message Data Types"): the encoders of the messages a client sends and the decoders of
-- the messages a server sends. Every message but the startup ones is a type byte, an Int32 length that counts itself and
-- not the type byte, and the body; integers are big-endian. The decoders check every length and every terminator:
-- a malformed message raises `ProtocolViolationError`, and nothing of the peer's bytes is evaluated before it is checked.
global <const> require, type, error, math, string, table, tostring, ipairs, pairs, next

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local errors = require("hecate.postgresql.errors")

local ProtocolViolationError = errors.ProtocolViolationError
local ArgumentError = core.ArgumentError
local pack, unpack = string.pack, string.unpack

--- The codec of the protocol messages.
---@class hecate.postgresql.messages
local M = {}

--- The protocol version this driver speaks: 3.0 (Int32 196608).
M.PROTOCOL_VERSION = 196608
--- The request code of `SSLRequest` (section "Message Formats").
M.SSL_REQUEST_CODE = 80877103
--- The request code of `CancelRequest`.
M.CANCEL_REQUEST_CODE = 80877102
--- The largest message body accepted by default: the server's own limit for one allocation (1 GiB - 1).
M.DEFAULT_MAX_MESSAGE = 0x3fffffff

-- ---------------------------------------------------------------------------------------------------------------
-- Encoders

--- A string of the protocol ends with a NUL byte, so it cannot contain one.
---@param value any
---@param what string
---@return string
local function text(value, what)
  if type(value) ~= "string" or value:find("\0", 1, true) then
    error(ArgumentError(("postgresql: %s must be a string without a NUL byte"):format(what)), 3)
  end
  return value .. "\0"
end

---@param tag string  one character
---@param body string
---@return string
local function framed(tag, body)
  if #body > 0x7ffffffb then error(ArgumentError("postgresql: a message of more than 2 GiB cannot be sent"), 3) end
  return pack(">c1I4", tag, #body + 4) .. body
end

--- `StartupMessage`: protocol 3.0 and the parameters (`user` is required; `database`, `client_encoding` and run-time
--- parameters follow). The parameters are written in the order of `names` (a list), so the bytes are reproducible.
---@param parameters table<string, string>
---@return string
function M.startup(parameters)
  if type(parameters) ~= "table" or type(parameters.user) ~= "string" then
    error(ArgumentError("postgresql: the startup message needs a user"), 2)
  end
  local names = {}
  for name in pairs(parameters) do names[#names + 1] = name end
  table.sort(names, function(a, b)
    if a == "user" then return b ~= "user" end
    if b == "user" then return false end
    return a < b
  end)
  local parts = { pack(">I4", M.PROTOCOL_VERSION) }
  for _, name in ipairs(names) do
    parts[#parts + 1] = text(name, "a startup parameter name")
    parts[#parts + 1] = text(parameters[name], "the value of the startup parameter " .. name)
  end
  parts[#parts + 1] = "\0"
  local body = table.concat(parts)
  return pack(">I4", #body + 4) .. body
end

--- `SSLRequest`: the eight bytes that ask the server for TLS (the server answers one byte, `S` or `N`).
---@return string
function M.ssl_request() return pack(">I4I4", 8, M.SSL_REQUEST_CODE) end

--- `CancelRequest` for the backend `pid` with its secret key (sent on a new connection).
---@param pid integer
---@param secret string  the key bytes of `BackendKeyData`
---@return string
function M.cancel_request(pid, secret)
  return pack(">I4I4I4", 12 + #secret, M.CANCEL_REQUEST_CODE, pid) .. secret
end

--- `PasswordMessage` (cleartext password).
---@param password string
---@return string
function M.password(password) return framed("p", text(password, "the password")) end

--- `SASLInitialResponse`: the mechanism name and the client-first message.
---@param mechanism string
---@param initial string
---@return string
function M.sasl_initial_response(mechanism, initial)
  return framed("p", text(mechanism, "the mechanism name") .. pack(">i4", #initial) .. initial)
end

--- `SASLResponse`: a client message of the SASL exchange.
---@param data string
---@return string
function M.sasl_response(data) return framed("p", data) end

--- `Query` (the simple query protocol).
---@param sql string
---@return string
function M.query(sql) return framed("Q", text(sql, "the statement")) end

--- `Parse`: prepares `sql` as the statement `name` ("" is the unnamed one), with parameter type OIDs (0 leaves one to the server).
---@param name string
---@param sql string
---@param oids? integer[]
---@return string
function M.parse(name, sql, oids)
  oids = oids or {}
  local parts = { text(name, "the statement name"), text(sql, "the statement"), pack(">I2", #oids) }
  for _, oid in ipairs(oids) do parts[#parts + 1] = pack(">I4", oid) end
  return framed("P", table.concat(parts))
end

--- `Bind`: binds `values` (strings, `false` for NULL) to the statement `statement` in the portal `portal`. `formats[i]` is 0 (text) or 1
--- (binary) for the parameter i, `result_formats` likewise for the result attributes (one code for all is allowed).
---@param portal string
---@param statement string
---@param formats integer[]
---@param values (string|false)[]
---@param result_formats integer[]
---@return string
function M.bind(portal, statement, formats, values, result_formats)
  local count = #values
  if count > 0xffff then error(ArgumentError("postgresql: a statement takes at most 65535 parameters"), 2) end
  local parts = { text(portal, "the portal name"), text(statement, "the statement name"), pack(">I2", #formats) }
  for _, code in ipairs(formats) do parts[#parts + 1] = pack(">I2", code) end
  parts[#parts + 1] = pack(">I2", count)
  for i = 1, count do
    local value = values[i]
    if value == false then parts[#parts + 1] = pack(">i4", -1)
    else parts[#parts + 1] = pack(">I4", #value) .. value end
  end
  parts[#parts + 1] = pack(">I2", #result_formats)
  for _, code in ipairs(result_formats) do parts[#parts + 1] = pack(">I2", code) end
  return framed("B", table.concat(parts))
end

--- `Describe` of a prepared statement (`"S"`) or a portal (`"P"`).
---@param kind "S"|"P"
---@param name string
---@return string
function M.describe(kind, name)
  if kind ~= "S" and kind ~= "P" then error(ArgumentError("postgresql: describe takes S or P"), 2) end
  return framed("D", kind .. text(name, "the name"))
end

--- `Execute` of a portal, returning at most `max_rows` rows (0: all).
---@param portal string
---@param max_rows? integer
---@return string
function M.execute(portal, max_rows) return framed("E", text(portal, "the portal name") .. pack(">I4", max_rows or 0)) end

--- `Close` of a prepared statement (`"S"`) or a portal (`"P"`).
---@param kind "S"|"P"
---@param name string
---@return string
function M.close(kind, name)
  if kind ~= "S" and kind ~= "P" then error(ArgumentError("postgresql: close takes S or P"), 2) end
  return framed("C", kind .. text(name, "the name"))
end

--- `Sync`: ends an extended-query batch; the server answers `ReadyForQuery`.
---@return string
function M.sync() return "S\0\0\0\4" end

--- `Flush`.
---@return string
function M.flush() return "H\0\0\0\4" end

--- `Terminate`.
---@return string
function M.terminate() return "X\0\0\0\4" end

--- `CopyData` (one chunk of a COPY stream).
---@param data string
---@return string
function M.copy_data(data) return framed("d", data) end

--- `CopyDone`.
---@return string
function M.copy_done() return "c\0\0\0\4" end

--- `CopyFail`: aborts a COPY FROM STDIN; `reason` is the text of the error the server raises (it appears in the server's log: no data).
---@param reason string
---@return string
function M.copy_fail(reason) return framed("f", text(reason, "the reason")) end

-- ---------------------------------------------------------------------------------------------------------------
-- Decoders

local NAMES = {
  R = "Authentication", S = "ParameterStatus", K = "BackendKeyData", Z = "ReadyForQuery", T = "RowDescription",
  D = "DataRow", C = "CommandComplete", E = "ErrorResponse", N = "NoticeResponse", ["1"] = "ParseComplete",
  ["2"] = "BindComplete", ["3"] = "CloseComplete", n = "NoData", t = "ParameterDescription", s = "PortalSuspended",
  I = "EmptyQueryResponse", A = "NotificationResponse", G = "CopyInResponse", H = "CopyOutResponse",
  W = "CopyBothResponse", d = "CopyData", c = "CopyDone", v = "NegotiateProtocolVersion",
}
--- The name of the message a backend type byte stands for (`nil` for a byte the protocol does not define).
---@param tag string
---@return string|nil
function M.name_of(tag) return NAMES[tag] end

---@param tag string
---@param reason string
local function bad(tag, reason)
  error(ProtocolViolationError({
    message = ("postgresql: malformed %s message: %s"):format(NAMES[tag] or ("type " .. ("%q"):format(tag)), reason),
    context = { tag = tag, reason = reason },
  }), 0)
end

-- A cursor over a message body; every read checks the bounds.
local function cursor(tag, body) return { tag = tag, body = body, pos = 1 } end

local function take_int(c, format, size)
  if c.pos + size - 1 > #c.body then bad(c.tag, "the body is too short") end
  local value, next_pos = unpack(format, c.body, c.pos)
  c.pos = next_pos
  return value
end
local function int32(c) return take_int(c, ">i4", 4) end
local function uint32(c) return take_int(c, ">I4", 4) end
local function int16(c) return take_int(c, ">i2", 2) end
local function uint16(c) return take_int(c, ">I2", 2) end
local function int8(c) return take_int(c, ">I1", 1) end

local function cstring(c)
  local stop = c.body:find("\0", c.pos, true)
  if not stop then bad(c.tag, "a string has no terminator") end
  local value = c.body:sub(c.pos, stop - 1)
  c.pos = stop + 1
  return value
end

local function bytes(c, count)
  if count < 0 or c.pos + count - 1 > #c.body then bad(c.tag, "the body is too short") end
  local value = c.body:sub(c.pos, c.pos + count - 1)
  c.pos = c.pos + count
  return value
end

local function finished(c)
  if c.pos ~= #c.body + 1 then bad(c.tag, "the body has trailing bytes") end
end

--- The authentication request codes of `AuthenticationXxx` messages.
M.AUTH = {
  OK = 0, KERBEROS_V5 = 2, CLEARTEXT_PASSWORD = 3, MD5_PASSWORD = 5, GSS = 7, GSS_CONTINUE = 8, SSPI = 9, SASL = 10,
  SASL_CONTINUE = 11, SASL_FINAL = 12,
}

local DECODERS = {}

DECODERS.R = function(c)
  local code = int32(c)
  local message = { code = code }
  if code == 0 or code == 2 or code == 3 or code == 7 or code == 9 then
    finished(c)
  elseif code == 5 then
    message.salt = bytes(c, 4)
    finished(c)
  elseif code == 10 then
    local mechanisms = {}
    while true do
      local name = cstring(c)
      if name == "" then break end
      mechanisms[#mechanisms + 1] = name
    end
    finished(c)
    message.mechanisms = mechanisms
  elseif code == 8 or code == 11 or code == 12 then
    message.data = c.body:sub(c.pos)
    c.pos = #c.body + 1
  else
    bad("R", "unknown authentication code " .. tostring(code))
  end
  return message
end

DECODERS.S = function(c)
  local message = { name = cstring(c), value = cstring(c) }
  finished(c)
  return message
end

DECODERS.K = function(c)
  local pid = int32(c)
  local secret = c.body:sub(c.pos)
  if #secret < 4 or #secret > 256 then bad("K", "the secret key has an invalid length") end
  c.pos = #c.body + 1
  return { pid = pid, secret = secret }
end

DECODERS.Z = function(c)
  local status = bytes(c, 1)
  finished(c)
  if status ~= "I" and status ~= "T" and status ~= "E" then bad("Z", "unknown transaction status") end
  return { status = status }
end

DECODERS.T = function(c)
  local count = uint16(c)
  local fields = {}
  for i = 1, count do
    fields[i] = {
      name = cstring(c), table_oid = uint32(c), attribute = int16(c), type_oid = uint32(c), size = int16(c),
      modifier = int32(c), format = uint16(c),
    }
  end
  finished(c)
  return { fields = fields }
end

--- A DataRow is the list of its values: a string, or `false` for NULL.
DECODERS.D = function(c)
  local count = uint16(c)
  local values = {}
  for i = 1, count do
    local length = int32(c)
    if length == -1 then values[i] = false
    elseif length < 0 then bad("D", "a value has a negative length")
    else values[i] = bytes(c, length) end
  end
  finished(c)
  return values
end

DECODERS.C = function(c)
  local message = { command_tag = cstring(c) }
  finished(c)
  return message
end

--- The field names of `ErrorResponse` and `NoticeResponse`, by field type byte (section "Error and Notice Message Fields").
local FIELDS = {
  S = "severity", V = "severity_nonlocalized", C = "sqlstate", M = "message", D = "detail", H = "hint",
  P = "position", p = "internal_position", q = "internal_query", W = "where", s = "schema", t = "table",
  c = "column", d = "datatype", n = "constraint", F = "file", L = "line", R = "routine",
}

local function decode_fields(c)
  local fields = {}
  while true do
    local code = bytes(c, 1)
    if code == "\0" then break end
    local value = cstring(c)
    local name = FIELDS[code]
    if name then fields[name] = value end -- an unknown field is ignored, as the protocol requires
  end
  finished(c)
  return fields
end
DECODERS.E = decode_fields
DECODERS.N = decode_fields

local function empty(tag)
  return function(c)
    finished(c)
    return {}
  end
end
for _, tag in ipairs({ "1", "2", "3", "n", "s", "I", "c" }) do DECODERS[tag] = empty(tag) end

DECODERS.t = function(c)
  local count = uint16(c)
  local oids = {}
  for i = 1, count do oids[i] = uint32(c) end
  finished(c)
  return { oids = oids }
end

DECODERS.A = function(c)
  local message = { pid = int32(c), channel = cstring(c), payload = cstring(c) }
  finished(c)
  return message
end

local function copy_response(c)
  local overall = int8(c)
  local count = uint16(c)
  local formats = {}
  for i = 1, count do formats[i] = uint16(c) end
  finished(c)
  if overall ~= 0 and overall ~= 1 then bad(c.tag, "the overall format is neither text nor binary") end
  return { format = overall, formats = formats }
end
DECODERS.G = copy_response
DECODERS.H = copy_response
DECODERS.W = copy_response

DECODERS.d = function(c)
  local data = c.body:sub(c.pos)
  c.pos = #c.body + 1
  return { data = data }
end

DECODERS.v = function(c)
  local message = { newest_minor = int32(c) }
  local count = int32(c)
  if count < 0 then bad("v", "a negative number of options") end
  local options = {}
  for i = 1, count do options[i] = cstring(c) end
  finished(c)
  message.options = options
  return message
end

--- Decodes the body of the backend message of type `tag`.
---
--- Raises `ProtocolViolationError` when the type is unknown or the body is malformed.
---@param tag string  the type byte
---@param body string
---@return table message  the fields depend on the type (`DataRow` is the list of values: a string, or `false` for NULL)
function M.decode(tag, body)
  local decoder = DECODERS[tag]
  if not decoder then bad(tag, "the type byte is not a message of the protocol") end
  return decoder(cursor(tag, body))
end

--- Seconds a message body may take to arrive once its header was read.
M.BODY_SHIELD = 30

--- Reads one message (*suspends*): returns its type byte and its decoded body. Waiting for the header is cancellable and
--- loses nothing (the reader keeps what it received); the body is then read under a shield, so that a cancellation never
--- leaves the stream in the middle of a message. A body longer than `max_size` raises `ProtocolError` before it is read.
---@async
---@param reader hecate.net.BufferedReader|hecate.postgresql.Input
---@param max_size? integer  default `DEFAULT_MAX_MESSAGE`
---@return string tag
---@return table message
function M.read(reader, max_size)
  local header = reader:read_exact(5)
  local tag, length = unpack(">c1I4", header)
  if length < 4 then bad(tag, "the length is smaller than its own size") end
  local size = length - 4
  local limit = max_size or M.DEFAULT_MAX_MESSAGE
  local body
  if size == 0 or reader:buffered() >= size then
    body = reader:read_exact(size, limit)
  else
    body = reactor.shield(M.BODY_SHIELD, reader.read_exact, reader, size, limit)
  end
  return tag, M.decode(tag, body)
end

return M
