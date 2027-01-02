-- The compact serialisation of a JSON Web Signature (RFC 7515), read for verification only (ADR 0039).
global <const> require

local utils = require("luasodium.utils")
local auth = require("luasodium.crypto_auth")
local sign = require("luasodium.crypto_sign")

local jws = {}

--- The length in bytes of the key of each algorithm: the shared secret of `HS256` (libsodium takes 32 bytes, the least
--- RFC 7518 section 3.2 allows) and the public key of `EdDSA` (Ed25519, RFC 8037).
---@type table<string, integer>
jws.KEY_LENGTHS = { HS256 = auth.crypto_auth_hmacsha256_KEYBYTES, EdDSA = sign.crypto_sign_PUBLICKEYBYTES }

--- Decodes base64url without padding (RFC 7515, section 2); nil for any other text, a non-canonical one included.
---
--- Complexity: time O(n), space O(n)
--- n length of the text
---@param text string
---@return string?
function jws.decode_base64url(text)
  -- The decoder of `luasodium` returns what it did not read as a second value.
  local bytes, rest = utils.sodium_base642bin(text, utils.sodium_base64_VARIANT_URLSAFE_NO_PADDING)
  if rest ~= nil then return nil end
  return bytes
end

--- Tells whether a signature is that of the signing input under the key, in constant time with respect to both.
---
--- Complexity: time O(n), space O(1)
--- n length of the signing input
---@param algorithm "HS256"|"EdDSA"
---@param key string  of `jws.KEY_LENGTHS[algorithm]` bytes
---@param input string
---@param signature string
---@return boolean
function jws.signature_verifies(algorithm, key, input, signature)
  if algorithm == "HS256" then
    return #signature == auth.crypto_auth_hmacsha256_BYTES
      and auth.crypto_auth_hmacsha256_verify(signature, input, key) == true
  end
  return #signature == sign.crypto_sign_BYTES and sign.crypto_sign_verify_detached(signature, input, key) == true
end

return jws
