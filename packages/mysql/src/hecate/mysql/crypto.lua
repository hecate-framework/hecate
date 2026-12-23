-- The cryptographic primitive `caching_sha2_password` needs, behind a seam: SHA-256 comes from `luasodium` (ADR 0030, OQ-45; no
-- package writes a hash of its own). `luasodium` is loaded on first use. There is no RSA primitive in `luasodium`, so the
-- public-key exchange of `caching_sha2_password` is not supported (the login over TLS is: see `hecate.mysql.auth`).
global <const> require, pcall, error

local errors = require("hecate.mysql.errors")

--- The cryptographic seam of the driver.
---@class hecate.mysql.crypto
local M = {}

---@type table|nil
local provider

--- Replaces the library behind the seam (tests give a double; `nil` restores `luasodium`). The provider has
--- `crypto_hash_sha256(message)`.
---@param replacement table|nil
function M.set_provider(replacement) provider = replacement end

local function library()
  if provider then return provider end
  local ok, loaded = pcall(require, "luasodium")
  if not ok then
    error(errors.AuthenticationError({
      message = "mysql: caching_sha2_password needs the luasodium rock (ADR 0030): install it with `luarocks install luasodium`",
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

--- The standard hexadecimal text of `bytes`, lower case (for diagnostics and tests).
---@param bytes string
---@return string
function M.hex(bytes) return (bytes:gsub(".", function(c) return ("%02x"):format(c:byte()) end)) end

return M
