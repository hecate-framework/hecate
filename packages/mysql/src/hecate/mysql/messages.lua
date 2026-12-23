-- The messages of the connection phase of the MySQL protocol (MySQL Internals, "Connection Phase"; "Protocol::Handshake" v10,
-- "Protocol::HandshakeResponse41", "Protocol::SSLRequest", "Protocol::AuthSwitchRequest", "Protocol::AuthMoreData") and the
-- generic response packets ("OK_Packet", "ERR_Packet", "EOF_Packet"), with the MariaDB extension of the capability flags
-- (MariaDB Knowledge Base, "Connection": the server version carries the `5.5.5-` prefix, the extended capabilities travel in the
-- reserved bytes of the handshake).
global <const> require, error, string, table, math

local packet = require("hecate.mysql.packet")
local errors = require("hecate.mysql.errors")

local ProtocolViolationError = errors.ProtocolViolationError
local pack = string.pack

--- The codec of the protocol messages.
---@class hecate.mysql.messages
local M = {}

--- Capability flags (MySQL Internals, "Capability Flags").
M.CAPABILITY = {
  LONG_PASSWORD = 0x1, FOUND_ROWS = 0x2, LONG_FLAG = 0x4, CONNECT_WITH_DB = 0x8, PROTOCOL_41 = 0x200, SSL = 0x800,
  TRANSACTIONS = 0x2000, SECURE_CONNECTION = 0x8000, MULTI_STATEMENTS = 0x10000, MULTI_RESULTS = 0x20000,
  PS_MULTI_RESULTS = 0x40000, PLUGIN_AUTH = 0x80000, CONNECT_ATTRS = 0x100000, PLUGIN_AUTH_LENENC_CLIENT_DATA = 0x200000,
  SESSION_TRACK = 0x800000, DEPRECATE_EOF = 0x1000000,
}
local C = M.CAPABILITY

--- Server status flags of an OK or EOF packet.
M.STATUS = { IN_TRANS = 0x1, AUTOCOMMIT = 0x2, MORE_RESULTS_EXISTS = 0x8, SESSION_STATE_CHANGED = 0x4000 }

--- The collation id of `utf8mb4_general_ci` (utf8mb4), known to every MySQL and MariaDB server (`utf8mb4_0900_ai_ci`, 255, is
--- MySQL 8 only): the session then sets the collation it wants. Negotiating the charset in the handshake avoids a `SET NAMES`.
M.CHARSET_UTF8MB4 = 45

--- The capability flags the driver always asks for (the server's own flags are intersected with them).
M.BASE_CAPABILITIES = C.LONG_PASSWORD | C.LONG_FLAG | C.PROTOCOL_41 | C.TRANSACTIONS | C.SECURE_CONNECTION | C.MULTI_RESULTS
  | C.PS_MULTI_RESULTS | C.PLUGIN_AUTH | C.PLUGIN_AUTH_LENENC_CLIENT_DATA

--- The largest packet the client accepts from the server, announced in the response (16 MiB).
M.MAX_PACKET_SIZE = 0x1000000

local function violation(reason, message)
  return ProtocolViolationError({ message = "mysql: " .. message, context = { reason = reason } })
end

--- The decoded `Protocol::Handshake` (version 10).
---@class hecate.mysql.Handshake
---@field server_version string  as sent, without the MariaDB `5.5.5-` replication-compatibility prefix
---@field is_mariadb boolean
---@field connection_id integer
---@field nonce string  the 20 bytes of authentication data (without the trailing NUL)
---@field capabilities integer  the server's capability flags
---@field charset integer  the server's default collation id
---@field status integer  the server status flags
---@field plugin string|nil  the default authentication plugin of the server

--- Decodes a handshake packet. A first byte `0xff` is an `ERR_Packet` (the server refused the connection) and is left to the
--- caller. Protocol versions other than 10, and servers without `PROTOCOL_41` or `PLUGIN_AUTH`, are refused.
---@param payload string
---@return hecate.mysql.Handshake
function M.parse_handshake(payload)
  local pos
  local version
  version, pos = packet.read_uint(payload, 1, 1)
  if version ~= 10 then
    error(violation("unsupported_server", ("the server speaks protocol version %d, not 10"):format(version)), 0)
  end
  local server_version, part1, filler, low, charset, status, high, auth_length
  server_version, pos = packet.read_nul_string(payload, pos)
  local connection_id
  connection_id, pos = packet.read_uint(payload, pos, 4)
  part1, pos = packet.read_bytes(payload, pos, 8)
  filler, pos = packet.read_uint(payload, pos, 1)
  if filler ~= 0 then error(violation("bad_handshake", "the handshake filler is not 0"), 0) end
  low, pos = packet.read_uint(payload, pos, 2)
  charset, pos = packet.read_uint(payload, pos, 1)
  status, pos = packet.read_uint(payload, pos, 2)
  high, pos = packet.read_uint(payload, pos, 2)
  auth_length, pos = packet.read_uint(payload, pos, 1)
  pos = pos + 10 -- reserved (MariaDB keeps its extended capabilities here)
  if pos > #payload + 1 then error(violation("truncated", "the handshake ends in its reserved bytes"), 0) end
  local capabilities = low | (high << 16)
  if capabilities & C.PROTOCOL_41 == 0 or capabilities & C.PLUGIN_AUTH == 0 then
    error(violation("unsupported_server", "the server lacks CLIENT_PROTOCOL_41 or CLIENT_PLUGIN_AUTH"), 0)
  end
  -- the second part of the nonce: max(13, auth_length - 8) bytes, the last one a NUL
  local length = math.max(13, auth_length - 8)
  local part2
  part2, pos = packet.read_bytes(payload, pos, length)
  local plugin = nil
  if pos <= #payload then plugin = packet.read_nul_string(payload, pos, true) end
  local nonce = (part1 .. part2):gsub("%z$", "")
  if #nonce ~= 20 then error(violation("bad_handshake", "the authentication data is not 20 bytes"), 0) end
  local is_mariadb = server_version:find("MariaDB", 1, true) ~= nil
  server_version = server_version:gsub("^5%.5%.5%-", "")
  return { server_version = server_version, is_mariadb = is_mariadb, connection_id = connection_id, nonce = nonce,
    capabilities = capabilities, charset = charset, status = status, plugin = plugin }
end

--- The 32 bytes both `SSLRequest` and `HandshakeResponse41` start with.
---@param capabilities integer
---@param charset integer
---@return string
local function response_head(capabilities, charset)
  return pack("<I4I4B", capabilities, M.MAX_PACKET_SIZE, charset) .. string.rep("\0", 23)
end

--- Encodes `Protocol::SSLRequest`: the head of the response, sent before the TLS handshake.
---@param capabilities integer  including `SSL`
---@param charset integer
---@return string
function M.ssl_request(capabilities, charset) return response_head(capabilities, charset) end

--- Fields of `Protocol::HandshakeResponse41`.
---@class hecate.mysql.HandshakeResponseFields
---@field capabilities integer
---@field charset integer
---@field user string
---@field auth_response string  the scramble (empty for an empty password)
---@field database? string
---@field plugin string  the authentication plugin the response is for

--- Encodes `Protocol::HandshakeResponse41` (with `PLUGIN_AUTH_LENENC_CLIENT_DATA`, the auth response is length-encoded).
---@param fields hecate.mysql.HandshakeResponseFields
---@return string
function M.handshake_response(fields)
  local caps = fields.capabilities
  local parts = { response_head(caps, fields.charset), fields.user, "\0", packet.lenenc_string(fields.auth_response) }
  if fields.database and caps & C.CONNECT_WITH_DB ~= 0 then parts[#parts + 1] = fields.database .. "\0" end
  parts[#parts + 1] = fields.plugin .. "\0"
  return table.concat(parts)
end

--- Encodes a bare authentication response (the packet after an `AuthSwitchRequest` or `AuthMoreData`).
---@param data string
---@return string
function M.auth_data(data) return data end

--- Encodes `COM_QUIT`.
---@return string
function M.quit() return "\1" end

--- Encodes `COM_QUERY` (MySQL Internals, "COM_QUERY"): the text protocol. The statement is sent as it is: parameters are never
--- interpolated into it.
---@param text string
---@return string
function M.query(text) return "\3" .. text end

--- Encodes `COM_PING`.
---@return string
function M.ping() return "\14" end

--- Encodes `COM_RESET_CONNECTION` (MySQL 5.7.3, MariaDB 10.2.4): drops the session state and any open transaction.
---@return string
function M.reset_connection() return "\31" end

--- Column types (MySQL Internals, "Column Type"), by code, as the names reported in `hecate.sql.Column.type`.
---@type table<integer, string>
M.TYPE_NAMES = {
  [0] = "decimal", [1] = "tinyint", [2] = "smallint", [3] = "int", [4] = "float", [5] = "double", [6] = "null",
  [7] = "timestamp", [8] = "bigint", [9] = "mediumint", [10] = "date", [11] = "time", [12] = "datetime", [13] = "year",
  [15] = "varchar", [16] = "bit", [245] = "json", [246] = "decimal", [247] = "enum", [248] = "set", [249] = "tinyblob",
  [250] = "mediumblob", [251] = "longblob", [252] = "blob", [253] = "varchar", [254] = "char", [255] = "geometry",
}

--- One column of a text result set (`Protocol::ColumnDefinition41`).
---@class hecate.mysql.ColumnDefinition
---@field name string  the alias in the statement
---@field table string
---@field charset integer  63 is `binary`
---@field length integer
---@field type integer  the code of the column type
---@field flags integer
---@field decimals integer

--- Decodes `Protocol::ColumnDefinition41` (MySQL Internals, "Protocol::ColumnDefinition41").
---@param payload string
---@return hecate.mysql.ColumnDefinition
function M.parse_column_definition(payload)
  local pos, catalog, schema, tbl, org_table, name, org_name = 1, nil, nil, nil, nil, nil, nil
  catalog, pos = packet.read_lenenc_string(payload, pos)
  schema, pos = packet.read_lenenc_string(payload, pos)
  tbl, pos = packet.read_lenenc_string(payload, pos)
  org_table, pos = packet.read_lenenc_string(payload, pos)
  name, pos = packet.read_lenenc_string(payload, pos)
  org_name, pos = packet.read_lenenc_string(payload, pos)
  if catalog == nil or name == nil or tbl == nil then error(violation("unexpected_packet", "a column definition holds a NULL"), 0) end
  local fixed
  fixed, pos = packet.read_lenenc_int(payload, pos)
  if fixed == nil or fixed < 12 then error(violation("unexpected_packet", "a column definition has a short fixed part"), 0) end
  local charset, length, kind, flags, decimals
  charset, pos = packet.read_uint(payload, pos, 2)
  length, pos = packet.read_uint(payload, pos, 4)
  kind, pos = packet.read_uint(payload, pos, 1)
  flags, pos = packet.read_uint(payload, pos, 2)
  decimals = packet.read_uint(payload, pos, 1)
  return { name = name, table = tbl, charset = charset, length = length, type = kind, flags = flags, decimals = decimals }
end

--- Decodes a row of the text protocol (MySQL Internals, "Protocol::ProtocolText::ResultsetRow"): one length-encoded string per
--- column; the NULL marker `0xfb` gives `false`. Bytes after the last value are a protocol violation.
---@param payload string
---@param count integer
---@return (string|false)[] values  `false` stands for NULL
function M.parse_text_row(payload, count)
  local values, pos = {}, 1
  for i = 1, count do
    local value
    value, pos = packet.read_lenenc_string(payload, pos)
    if value == nil then value = false end
    values[i] = value
  end
  if pos <= #payload then error(violation("unexpected_packet", "a row has bytes after its last value"), 0) end
  return values
end

--- The kinds of packet of the response phase.
---@alias hecate.mysql.PacketKind "ok"|"err"|"eof"|"auth_switch"|"auth_more_data"|"other"

--- Classifies a response packet by its first byte (`0x00` OK, `0xff` ERR, `0xfe` EOF when shorter than 9 bytes and an
--- `AuthSwitchRequest` otherwise, `0x01` `AuthMoreData`).
---@param payload string
---@return hecate.mysql.PacketKind
function M.kind(payload)
  local first = payload:byte(1)
  if first == 0x00 then return "ok" end
  if first == 0xff then return "err" end
  if first == 0xfe then return #payload < 9 and "eof" or "auth_switch" end
  if first == 0x01 then return "auth_more_data" end
  return "other"
end

--- The decoded `OK_Packet`.
---@class hecate.mysql.OkPacket
---@field affected_rows integer
---@field last_insert_id integer
---@field status integer
---@field warnings integer
---@field info string

--- Decodes an `OK_Packet` (protocol 4.1, without session tracking).
---@param payload string
---@return hecate.mysql.OkPacket
function M.parse_ok(payload)
  if payload:byte(1) ~= 0x00 and payload:byte(1) ~= 0xfe then error(violation("unexpected_packet", "not an OK packet"), 0) end
  local affected, insert_id, status, warnings, pos
  affected, pos = packet.read_lenenc_int(payload, 2)
  insert_id, pos = packet.read_lenenc_int(payload, pos)
  status, pos = packet.read_uint(payload, pos, 2)
  warnings, pos = packet.read_uint(payload, pos, 2)
  return { affected_rows = affected or 0, last_insert_id = insert_id or 0, status = status, warnings = warnings,
    info = payload:sub(pos) }
end

--- Decodes an `ERR_Packet`: the error code, the SQLSTATE (after the `#` marker, absent before the handshake) and the message.
---@param payload string
---@return hecate.mysql.ErrPacket
function M.parse_err(payload)
  if payload:byte(1) ~= 0xff then error(violation("unexpected_packet", "not an ERR packet"), 0) end
  local code, pos = packet.read_uint(payload, 2, 2)
  local sqlstate
  if payload:sub(pos, pos) == "#" then
    sqlstate, pos = packet.read_bytes(payload, pos + 1, 5)
  end
  return { code = code, sqlstate = sqlstate, message = payload:sub(pos) }
end

--- Decodes an `EOF_Packet`.
---@param payload string
---@return { warnings: integer, status: integer }
function M.parse_eof(payload)
  if payload:byte(1) ~= 0xfe or #payload >= 9 then error(violation("unexpected_packet", "not an EOF packet"), 0) end
  local warnings, pos = packet.read_uint(payload, 2, 2)
  local status = packet.read_uint(payload, pos, 2)
  return { warnings = warnings, status = status }
end

--- Decodes an `AuthSwitchRequest`: the plugin name and its data (the NUL that ends the data is removed).
---@param payload string
---@return string plugin
---@return string data
function M.parse_auth_switch(payload)
  if payload:byte(1) ~= 0xfe then error(violation("unexpected_packet", "not an AuthSwitchRequest"), 0) end
  local plugin, pos = packet.read_nul_string(payload, 2)
  return plugin, (payload:sub(pos):gsub("%z$", ""))
end

return M
