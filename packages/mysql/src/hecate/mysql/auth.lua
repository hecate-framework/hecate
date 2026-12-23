-- Authentication plugins (MySQL Internals, "Authentication Method"; MySQL reference, "Caching SHA-2 Pluggable Authentication").
-- Supported: `caching_sha2_password`, the default plugin of MySQL 8. Refused with a clear error: `mysql_native_password`
-- (it needs SHA-1; OQ-45, resolved), `sha256_password`, `mysql_clear_password` and the others. The RSA public-key exchange of
-- `caching_sha2_password` (the full authentication on a connection without TLS) is refused too: no RSA primitive is
-- available without a new dependency (OQ-186, ADR 0030); use TLS, or a user whose password is in the server's cache.
global <const> require, error, string, table

local crypto = require("hecate.mysql.crypto")
local errors = require("hecate.mysql.errors")

--- The authentication helpers.
---@class hecate.mysql.auth
local M = {}

--- The name of the supported plugin.
M.CACHING_SHA2 = "caching_sha2_password"
--- `AuthMoreData` status byte: the fast authentication succeeded (an `OK_Packet` follows).
M.FAST_AUTH_SUCCESS = "\3"
--- `AuthMoreData` status byte: the server asks for the full authentication.
M.PERFORM_FULL_AUTH = "\4"

--- The scramble of `caching_sha2_password` for the fast authentication path:
--- `SHA256(password) XOR SHA256(SHA256(SHA256(password)) .. nonce)`. An empty password gives an empty response.
---@param password string
---@param nonce string  the 20 bytes the server sent
---@return string
function M.scramble(password, nonce)
  if password == "" then return "" end
  local stage1 = crypto.sha256(password)
  local mask = crypto.sha256(crypto.sha256(stage1) .. nonce)
  local out = {}
  for i = 1, 32 do out[i] = string.char(stage1:byte(i) ~ mask:byte(i)) end
  return table.concat(out)
end

--- The refusal of a plugin the driver does not implement.
---@param plugin string
---@return hecate.mysql.AuthenticationError
function M.unsupported(plugin)
  local hint = plugin == "mysql_native_password"
    and ": it needs SHA-1 (OQ-45); change the account to caching_sha2_password (ALTER USER ... IDENTIFIED WITH caching_sha2_password BY ...)"
    or ": use caching_sha2_password"
  return errors.AuthenticationError({
    message = ("mysql: the server asks for the authentication plugin %q, which is not supported%s"):format(plugin, hint),
    context = { reason = "unsupported_method", method = plugin },
  })
end

--- The refusal of the full authentication without TLS.
---@return hecate.mysql.AuthenticationError
function M.rsa_unsupported()
  return errors.AuthenticationError({
    message = "mysql: caching_sha2_password asks for the full authentication, which needs TLS (the RSA public-key exchange is not supported):"
      .. " connect with tls = true",
    context = { reason = "rsa_unsupported", method = M.CACHING_SHA2 },
  })
end

return M
