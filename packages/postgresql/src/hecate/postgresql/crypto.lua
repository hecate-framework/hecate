-- The cryptographic primitives SCRAM-SHA-256 needs (RFC 5802, RFC 7677), behind a seam: SHA-256, HMAC-SHA-256 and random
-- bytes come from `luasodium` (ADR 0030, OQ-45; no package writes a hash of its own). `luasodium` is loaded on first use,
-- so a package that never logs in with SCRAM does not need it. PBKDF2 (RFC 8018, section 5.2) is written here over the
-- HMAC, because libsodium has none: its `crypto_auth_hmacsha256` takes a 32-byte key only, and the key of the first
-- PBKDF2 step is the password, so the HMAC is composed from the SHA-256 (RFC 2104).
global <const> require, pcall, error, type, string, tostring, table, math

local core = require("hecate.core")
local errors = require("hecate.postgresql.errors")

--- The cryptographic seam of the driver.
---@class hecate.postgresql.crypto
local M = {}

---@type table|nil
local provider

--- Replaces the library behind the seam (tests give a double; `nil` restores `luasodium`). The provider has
--- `crypto_hash_sha256(message)`, `randombytes_buf(count)` and `crypto_verify_32(a, b)`.
---@param replacement table|nil
function M.set_provider(replacement) provider = replacement end

local function library()
  if provider then return provider end
  local ok, loaded = pcall(require, "luasodium")
  if not ok then
    error(errors.AuthenticationError({
      message = "postgresql: SCRAM-SHA-256 needs the luasodium rock (ADR 0030): install it with `luarocks install luasodium`",
      context = { reason = "missing_crypto_library" },
    }), 0)
  end
  provider = loaded
  return provider
end

--- Whether the cryptographic library is available.
---@return boolean
function M.available() return (pcall(library)) end

--- SHA-256 of `message`, 32 raw bytes.
---@param message string
---@return string
function M.sha256(message) return library().crypto_hash_sha256(message) end

--- Random bytes from the operating system's generator.
---@param count integer
---@return string
function M.random_bytes(count) return library().randombytes_buf(count) end

--- Whether two 32-byte strings are equal, in constant time. Strings of another length are not equal.
---@param a string
---@param b string
---@return boolean
function M.equal32(a, b)
  if #a ~= 32 or #b ~= 32 then return false end
  return library().crypto_verify_32(a, b) == true
end

local function xor_pad(key, byte)
  local out = {}
  for i = 1, 64 do out[i] = string.char(key:byte(i) ~ byte) end
  return table.concat(out)
end

--- A keyed HMAC-SHA-256 (RFC 2104): returns `mac(message)`, the key schedule being done once.
---@param key string
---@return fun(message: string): string mac
local function hmac_with(key)
  local sha256 = M.sha256
  if #key > 64 then key = sha256(key) end
  key = key .. string.rep("\0", 64 - #key)
  local inner, outer = xor_pad(key, 0x36), xor_pad(key, 0x5c)
  return function(message) return sha256(outer .. sha256(inner .. message)) end
end

--- HMAC-SHA-256 (RFC 2104) of `message` under `key` of any length, 32 raw bytes.
---@param key string
---@param message string
---@return string
function M.hmac_sha256(key, message) return hmac_with(key)(message) end

--- PBKDF2 with HMAC-SHA-256 and a 32-byte output (RFC 8018, section 5.2, one block): the `Hi` function of SCRAM
--- (RFC 5802, section 2.2).
---@param password string
---@param salt string
---@param iterations integer  at least 1
---@return string
function M.pbkdf2_sha256(password, salt, iterations)
  if math.type(iterations) ~= "integer" or iterations < 1 then
    error(core.ArgumentError("postgresql.crypto: the iteration count must be a positive integer"), 2)
  end
  local mac = hmac_with(password)
  local u = mac(salt .. "\0\0\0\1")
  local a, b, c, d = string.unpack("<I8I8I8I8", u)
  for _ = 2, iterations do
    u = mac(u)
    local e, f, g, h = string.unpack("<I8I8I8I8", u)
    a, b, c, d = a ~ e, b ~ f, c ~ g, d ~ h
  end
  return string.pack("<I8I8I8I8", a, b, c, d)
end

--- The standard hexadecimal text of `bytes`, lower case (for diagnostics and tests).
---@param bytes string
---@return string
function M.hex(bytes) return (bytes:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end

return M
