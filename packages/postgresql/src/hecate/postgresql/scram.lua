-- The client side of SCRAM-SHA-256 (RFC 5802, RFC 7677) as PostgreSQL uses it (PostgreSQL documentation, "SASL
-- Authentication"): the client-first message, the client-final message with the proof, and the check of the server
-- signature. PostgreSQL takes the user name from the startup message, so, as libpq does, the client-first message
-- carries an empty user name (`n=`). The channel binding is not offered (`SCRAM-SHA-256-PLUS` is not used): the gs2
-- header is `n,,` (RFC 5802, section 7).
global <const> require, error, type, string, table, math, tonumber, tostring, pcall

local core = require("hecate.core")
local crypto = require("hecate.postgresql.crypto")
local errors = require("hecate.postgresql.errors")

--- The SCRAM-SHA-256 exchange of the client.
---@class hecate.postgresql.scram
local M = {}

--- The mechanism name (RFC 7677, section 3).
M.MECHANISM = "SCRAM-SHA-256"

--- The largest iteration count a server may ask for (`i=` of the server-first message). The derivation runs in Lua on
--- the thread of the reactor (about 2 ms per 1000 iterations), so a server cannot make the client compute for ever.
M.MAX_ITERATIONS = 100000

local ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local DECODE = {}
for i = 1, #ALPHABET do DECODE[ALPHABET:byte(i)] = i - 1 end

--- Base64 (RFC 4648, section 4), with padding.
---@param data string
---@return string
function M.base64_encode(data)
  local out = {}
  for i = 1, #data, 3 do
    local a, b, c = data:byte(i, i + 2)
    local n = (a << 16) | ((b or 0) << 8) | (c or 0)
    local s = ALPHABET:sub((n >> 18) + 1, (n >> 18) + 1) .. ALPHABET:sub(((n >> 12) & 63) + 1, ((n >> 12) & 63) + 1)
    s = s .. (b and ALPHABET:sub(((n >> 6) & 63) + 1, ((n >> 6) & 63) + 1) or "=")
    s = s .. (c and ALPHABET:sub((n & 63) + 1, (n & 63) + 1) or "=")
    out[#out + 1] = s
  end
  return table.concat(out)
end

--- Base64 decoding, strict: the alphabet, the padding and the length must be exact. Returns `nil` otherwise.
---@param text string
---@return string|nil
function M.base64_decode(text)
  if #text % 4 ~= 0 then return nil end
  local padding = #text > 0 and (text:match("=*$")) or ""
  if #padding > 2 then return nil end
  local body = text:sub(1, #text - #padding)
  local out = {}
  for i = 1, #text, 4 do
    local n, count = 0, 0
    for j = i, i + 3 do
      local byte = text:byte(j)
      local value
      if byte == 61 then
        if j <= #body then return nil end
        value = 0
      else
        value = DECODE[byte]
        if value == nil then return nil end
        count = count + 1
      end
      n = (n << 6) | value
    end
    local chunk = string.char((n >> 16) & 255, (n >> 8) & 255, n & 255)
    out[#out + 1] = count == 4 and chunk or chunk:sub(1, count - 1)
  end
  return table.concat(out)
end

---@param reason string
---@param message string
local function fail(reason, message)
  error(errors.AuthenticationError({ message = "postgresql: SCRAM-SHA-256 login failed: " .. message,
    context = { reason = reason, method = "scram-sha-256" } }), 0)
end

--- One SCRAM-SHA-256 exchange. It holds the password only until `final` has derived the proof.
---@class hecate.postgresql.ScramSession
---@field private _password? string
---@field private _nonce string
---@field private _bare string
---@field private _max_iterations integer
---@field private _auth_message? string
---@field private _server_signature? string
---@overload fun(password: string, options?: { nonce?: string, username?: string, max_iterations?: integer }): hecate.postgresql.ScramSession
local Session = core.class("ScramSession")

--- Starts an exchange for `password`. `options.nonce` fixes the client nonce (tests; default 18 random bytes,
--- base64) and `options.username` the user name of the first message (default empty, as libpq).
---@param password string
---@param options? { nonce?: string, username?: string, max_iterations?: integer }
function Session:init(password, options)
  options = options or {}
  if type(password) ~= "string" then error(core.ArgumentError("postgresql: the password must be a string"), 3) end
  self._password = password
  self._nonce = options.nonce or M.base64_encode(crypto.random_bytes(18))
  local username = (options.username or ""):gsub("=", "=3D"):gsub(",", "=2C")
  self._bare = "n=" .. username .. ",r=" .. self._nonce
  self._max_iterations = options.max_iterations or M.MAX_ITERATIONS
end

--- The client-first message (RFC 5802, section 7, `client-first-message`).
---@return string
function Session:first() return "n,," .. self._bare end

--- Reads the server-first message and returns the client-final message with the proof (RFC 5802, section 3).
---
--- Raises `AuthenticationError` (`scram_failed`) when the message is malformed, does not extend the client nonce,
--- or asks for more iterations than `max_iterations`.
---@param server_first string
---@return string client_final
function Session:final(server_first)
  local password = self._password
  if password == nil then fail("scram_failed", "the exchange is already finished") end
  local nonce, salt_text, count_text = server_first:match("^r=([^,]+),s=([^,]+),i=(%d+)")
  if not nonce then
    if server_first:sub(1, 2) == "e=" then fail("scram_failed", "the server refused the exchange (" .. errors.clean(server_first:sub(3)) .. ")") end
    fail("scram_failed", "the server-first message is malformed")
  end
  local rest = server_first:match("^r=[^,]+,s=[^,]+,i=%d+(.*)$")
  if rest ~= "" and rest:sub(1, 1) ~= "," then fail("scram_failed", "the server-first message is malformed") end
  if #nonce <= #self._nonce or nonce:sub(1, #self._nonce) ~= self._nonce then
    fail("scram_failed", "the server nonce does not extend the client nonce")
  end
  local salt = M.base64_decode(salt_text)
  if not salt or #salt == 0 then fail("scram_failed", "the salt is not valid base64") end
  local iterations = math.tointeger(tonumber(count_text))
  if not iterations or iterations < 1 then fail("scram_failed", "the iteration count is not positive") end
  if iterations > self._max_iterations then
    fail("scram_failed", ("the server asks for %d iterations, more than the %d accepted"):format(iterations,
      self._max_iterations))
  end
  ---@cast password string
  ---@cast salt string
  ---@cast iterations integer
  local salted = crypto.pbkdf2_sha256(password, salt, iterations)
  self._password = nil
  local client_key = crypto.hmac_sha256(salted, "Client Key")
  local stored_key = crypto.sha256(client_key)
  local without_proof = "c=biws,r=" .. nonce -- "biws" is base64("n,,"), the gs2 header
  local auth_message = self._bare .. "," .. server_first .. "," .. without_proof
  local signature = crypto.hmac_sha256(stored_key, auth_message)
  local proof = {}
  for i = 1, 32 do proof[i] = string.char(client_key:byte(i) ~ signature:byte(i)) end
  self._server_signature = crypto.hmac_sha256(crypto.hmac_sha256(salted, "Server Key"), auth_message)
  self._auth_message = auth_message
  return without_proof .. ",p=" .. M.base64_encode(table.concat(proof))
end

--- Checks the server-final message: the server proves it knows the verifier (RFC 5802, section 3, `ServerSignature`).
---
--- Raises `AuthenticationError` (`server_not_verified` when the signature differs, `scram_failed` otherwise).
---@param server_final string
function Session:verify(server_final)
  if self._server_signature == nil then fail("scram_failed", "the server-final message came before the client proof") end
  if server_final:sub(1, 2) == "e=" then fail("scram_failed", "the server refused the proof (" .. errors.clean(server_final:sub(3)) .. ")") end
  local text = server_final:match("^v=([^,]*)")
  local signature = text and M.base64_decode(text)
  if not signature or not crypto.equal32(signature, self._server_signature) then
    error(errors.AuthenticationError({ message = "postgresql: the server did not prove that it knows the password verifier",
      context = { reason = "server_not_verified", method = "scram-sha-256" } }), 0)
  end
end

return { Session = core.finalise(Session), MECHANISM = M.MECHANISM, MAX_ITERATIONS = M.MAX_ITERATIONS,
  base64_encode = M.base64_encode, base64_decode = M.base64_decode }
