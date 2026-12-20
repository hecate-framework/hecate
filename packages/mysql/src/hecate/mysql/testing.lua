-- Helpers of the unit tests (and of the tests of packages that script a MySQL server): the packets a server sends, built by
-- hand, and a deterministic stand-in for SHA-256.
global <const> require, string, table, math

local packet = require("hecate.mysql.packet")
local messages = require("hecate.mysql.messages")
local crypto = require("hecate.mysql.crypto")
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

return M
