-- Helpers of the unit tests (and of the tests of packages that script a MySQL server): the packets a server sends, built by
-- hand, and a deterministic stand-in for SHA-256.
global <const> require, string, table, math, ipairs, type

local packet = require("hecate.mysql.packet")
local messages = require("hecate.mysql.messages")
local crypto = require("hecate.mysql.crypto")
local ScriptedStream = require("hecate.mysql.scripted")
local C = messages.CAPABILITY

---@class hecate.mysql.testing
local M = {}

--- The 20-byte scramble used by `handshake` when none is given.
---@type string
M.NONCE = "abcdefghijklmnopqrst"

--- Installs a stand-in for SHA-256 (not a hash: the tests check the structure of what the driver computes).
function M.fake_sha256()
  crypto.set_provider({ crypto_hash_sha256 = function(message)
    local out, acc = {}, 7
    for i = 1, 32 do
      acc = (acc * 31 + (message:byte(((i - 1) % math.max(#message, 1)) + 1) or 0) + i + #message) % 256
      out[i] = string.char(acc)
    end
    return table.concat(out)
  end })
end

--- A handshake v10 payload.
---@param options? { capabilities?: integer, nonce?: string, version?: string, connection_id?: integer, charset?: integer, plugin?: string|false }
---@return string
function M.handshake(options)
  options = options or {}
  local caps = options.capabilities or (messages.BASE_CAPABILITIES | C.SSL | C.CONNECT_WITH_DB)
  local nonce = options.nonce or M.NONCE
  return table.concat({
    "\10", options.version or "8.0.36", "\0", string.pack("<I4", options.connection_id or 77), nonce:sub(1, 8), "\0",
    string.pack("<I2", caps & 0xffff), string.char(options.charset or 255), string.pack("<I2", 2),
    string.pack("<I2", caps >> 16), string.char(21), string.rep("\0", 10), nonce:sub(9) .. "\0",
    options.plugin == false and "" or ((options.plugin or "caching_sha2_password") .. "\0"),
  })
end

--- An OK packet payload with the given status flags (default 2).
---@param status? integer
---@return string
function M.ok(status) return "\0\0\0" .. string.pack("<I2I2", status or 2, 0) end
--- An ERR packet payload.
---@param code integer
---@param sqlstate? string
---@param message string
---@return string
function M.err(code, sqlstate, message)
  return "\255" .. string.pack("<I2", code) .. (sqlstate and ("#" .. sqlstate) or "") .. message
end
--- An authentication "more data" packet payload.
---@param byte string
---@return string
function M.more_data(byte) return "\1" .. byte end
--- An authentication switch request payload.
---@param plugin string
---@param data string
---@return string
function M.auth_switch(plugin, data) return "\254" .. plugin .. "\0" .. data .. "\0" end

--- Frames `payload` with sequence id `sequence`.
---@param payload string
---@param sequence integer
---@return string
function M.framed(payload, sequence) return (packet.frame(payload, sequence)) end

--- Splits written bytes into packets: a list of { sequence, payload }.
---@param bytes string
---@return { sequence: integer, payload: string }[]
function M.packets(bytes)
  local out, pos = {}, 1
  while pos <= #bytes do
    local length, sequence = string.unpack("<I3B", bytes, pos)
    out[#out + 1] = { sequence = sequence, payload = bytes:sub(pos + 4, pos + 3 + length) }
    pos = pos + 4 + length
  end
  return out
end

--- An OK packet payload with an affected-row count, a last insert id and status flags.
---@param affected integer
---@param insert_id? integer
---@param status? integer
---@return string
function M.ok_with(affected, insert_id, status)
  return "\0" .. packet.lenenc_int(affected) .. packet.lenenc_int(insert_id or 0) .. string.pack("<I2I2", status or 2, 0)
end

--- An EOF packet payload.
---@param status? integer
---@return string
function M.eof(status) return "\254" .. string.pack("<I2I2", 0, status or 2) end

--- A `ColumnDefinition41` payload (`type_code`: MySQL Internals, "Column Type").
---@param name string
---@param type_code integer
---@return string
function M.column(name, type_code)
  return table.concat({ packet.lenenc_string("def"), packet.lenenc_string("app"), packet.lenenc_string("t"),
    packet.lenenc_string("t"), packet.lenenc_string(name), packet.lenenc_string(name), "\12",
    string.pack("<I2I4BI2B", 45, 255, type_code, 0, 0), "\0\0" })
end

--- The payloads of a text result set: column count, definitions, EOF, one packet per row, EOF. `columns` is a list of
--- `{ name, type_code }`; a row is a list of strings, `false` standing for NULL.
---@param columns { [1]: string, [2]: integer }[]
---@param rows (string|false)[][]
---@param status? integer  the status flags of the final EOF
---@return string[]
function M.result_set(columns, rows, status)
  local out = { packet.lenenc_int(#columns) }
  for _, column in ipairs(columns) do out[#out + 1] = M.column(column[1], column[2]) end
  out[#out + 1] = M.eof()
  for _, row in ipairs(rows) do
    local parts = {}
    for i, value in ipairs(row) do parts[i] = value == false and "\251" or packet.lenenc_string(value --[[@as string]]) end
    for i = #row + 1, #columns do parts[i] = "\251" end
    out[#out + 1] = table.concat(parts)
  end
  out[#out + 1] = M.eof(status)
  return out
end

--- The answer to `COM_STMT_PREPARE`: the OK packet, then the definitions of `parameters` and of `columns` (each list followed by EOF).
---@param id integer
---@param parameters integer
---@param columns? { [1]: string, [2]: integer }[]
---@return string[]
function M.prepare_ok(id, parameters, columns)
  columns = columns or {}
  local out = { "\0" .. string.pack("<I4I2I2BI2", id, #columns, parameters, 0, 0) }
  if parameters > 0 then
    for i = 1, parameters do out[#out + 1] = M.column("?" .. i, 253) end
    out[#out + 1] = M.eof()
  end
  if #columns > 0 then
    for _, c in ipairs(columns) do out[#out + 1] = M.column(c[1], c[2]) end
    out[#out + 1] = M.eof()
  end
  return out
end

--- A scripted server that has already accepted the login (empty password, no TLS) and answers each command with what
--- `handler(payload)` returns: a payload, a list of payloads, or `nil` (no answer, as for `COM_QUIT`). Reply packets are numbered
--- from the sequence id after the command.
---@param handler fun(command: string): string|string[]|nil
---@param options? { version?: string, chunk_size?: integer }
---@return hecate.mysql.ScriptedStream
function M.session(handler, options)
  options = options or {}
  local stage = 0
  return ScriptedStream({
    replies = { M.framed(M.handshake({ version = options.version, capabilities = messages.BASE_CAPABILITIES }), 0) },
    chunk_size = options.chunk_size,
    responder = function(written)
      local packets = M.packets(written)
      local last = packets[#packets]
      local answer
      stage = stage + 1
      if stage == 1 then answer = M.ok() else answer = handler(last.payload) end
      if answer == nil then return nil end
      local sequence, out = (last.sequence + 1) & 0xff, {}
      for _, payload in ipairs(type(answer) == "table" and answer or { answer }) do
        out[#out + 1] = M.framed(payload --[[@as string]], sequence)
        sequence = (sequence + 1) & 0xff
      end
      return table.concat(out)
    end,
  })
end

return M
