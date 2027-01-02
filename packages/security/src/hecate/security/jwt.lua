-- Verification of a JSON Web Token (RFC 7519) as RFC 8725 asks (ADR 0039).
global <const> require, type, pairs, ipairs, error, pcall, os, math

local core = require("hecate.core")
local json = require("hecate.json")
local log = require("hecate.log")
local jws = require("hecate.security.internal.jws")
local Principal = require("hecate.security.principal")

-- The longest token read, in bytes: a bound on what one request makes the server decode before the signature is known.
local LONGEST = 8192

-- The claims of a token are a shallow object.
local DEPTH = 32

---@alias hecate.security.JwtRefusal
---| "malformed"      # not a compact JWS of two JSON objects, too long, or with a `crit` header parameter
---| "algorithm"      # `alg` is not the configured one
---| "signature"
---| "type"           # `typ` is not the expected one
---| "issuer"
---| "audience"
---| "expired"
---| "not_yet_valid"
---| "claims"         # a required claim is missing, or one has the wrong type

---@class hecate.security.JwtOptions
---@field algorithm "HS256"|"EdDSA"  the one algorithm accepted
---@field key string  32 bytes: the shared secret (`HS256`) or the public key (`EdDSA`)
---@field issuer string  the `iss` a token must have
---@field audience string  the audience `aud` must name
---@field type? string  the `typ` the header must have, such as `at+jwt` (default: not checked)
---@field leeway? number  seconds of difference accepted between the clocks (default 0)
---@field clock? fun(): number  the time in seconds since the epoch (default `os.time`)

--- Verifies the JSON Web Tokens of one issuer for one audience, signed with one algorithm and one key. It signs nothing.
---@class hecate.security.JwtVerifier
---@field private _algorithm "HS256"|"EdDSA"
---@field private _key string
---@field private _issuer string
---@field private _audience string
---@field private _type string?
---@field private _leeway number
---@field private _clock fun(): number
---@overload fun(options: hecate.security.JwtOptions): hecate.security.JwtVerifier
local JwtVerifier = core.class("JwtVerifier")

local OPTIONS = {
  algorithm = true, key = true, issuer = true, audience = true, type = true, leeway = true, clock = true,
}

---@param message string
---@param level? integer
local function refuse(message, level)
  error(core.ArgumentError("hecate.security.JwtVerifier: " .. message), level or 4)
end

---@param value any
---@return boolean
local function is_text(value) return type(value) == "string" and value ~= "" end

-- A media type without its `application/` prefix and in lower case (RFC 7515, section 4.1.9).
---@param value string
---@return string
local function media_type(value) return (value:lower():gsub("^application/", "")) end

--- Builds the verifier.
---
--- Raises `hecate.core.ArgumentError` for an unknown option, another algorithm than `HS256` and `EdDSA`, a key that is
--- not 32 bytes, an empty or missing `issuer` or `audience`, or an invalid `type`, `leeway` or `clock`.
---@param options hecate.security.JwtOptions
function JwtVerifier:init(options)
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then
      refuse("unknown option (valid: algorithm, key, issuer, audience, type, leeway, clock)")
    end
  end
  local length = jws.KEY_LENGTHS[options.algorithm]
  if not length then refuse('algorithm must be "HS256" or "EdDSA"') end
  if type(options.key) ~= "string" or #options.key ~= length then
    refuse(("key must be a string of %d bytes"):format(length))
  end
  if not is_text(options.issuer) then refuse("issuer must be a non-empty string") end
  if not is_text(options.audience) then refuse("audience must be a non-empty string") end
  if options.type ~= nil and not is_text(options.type) then refuse("type must be a non-empty string") end
  local leeway = options.leeway or 0
  -- The comparison is false for a NaN too.
  if type(leeway) ~= "number" or not (leeway >= 0 and leeway < math.huge) then
    refuse("leeway must be a finite number of seconds, 0 or more")
  end
  if options.clock ~= nil and type(options.clock) ~= "function" then refuse("clock must be a function") end
  self._algorithm = options.algorithm
  self._key = options.key
  self._issuer = options.issuer
  self._audience = options.audience
  self._type = options.type and media_type(options.type)
  self._leeway = leeway
  self._clock = options.clock or os.time
end

-- The JSON object encoded by a segment, or nil.
---@param segment string
---@return table<string, any>?
local function object(segment)
  local text = jws.decode_base64url(segment)
  if not text then return nil end
  local decoded, value = pcall(json.decode, text, { max_depth = DEPTH })
  if not decoded or type(value) ~= "table" or value == json.null or json.is_array(value) then return nil end
  return value
end

---@param audience any  the `aud` claim: a string or a list of strings (RFC 7519, section 4.1.3)
---@param expected string
---@return boolean
local function names(audience, expected)
  if audience == expected then return true end
  if not json.is_array(audience) then return false end
  for _, each in ipairs(audience) do
    if each == expected then return true end
  end
  return false
end

-- The principal of a token, or nil and why it is refused. The reason holds no part of the token.
---@private
---@param token string
---@return hecate.security.Principal?
---@return hecate.security.JwtRefusal?
function JwtVerifier:_read(token)
  if #token > LONGEST then return nil, "malformed" end
  local protected, payload, encoded = token:match("^([^.]*)%.([^.]*)%.([^.]*)$")
  if not protected then return nil, "malformed" end
  local header, signature = object(protected), jws.decode_base64url(encoded)
  -- No extension is understood, so a header that marks one as critical is refused (RFC 7515, section 4.1.11).
  if not header or not signature or header.crit ~= nil then return nil, "malformed" end
  if header.alg ~= self._algorithm then return nil, "algorithm" end
  if not jws.signature_verifies(self._algorithm, self._key, protected .. "." .. payload, signature) then
    return nil, "signature"
  end
  if self._type and (type(header.typ) ~= "string" or media_type(header.typ) ~= self._type) then
    return nil, "type"
  end
  local claims = object(payload)
  if not claims then return nil, "malformed" end
  if claims.iss ~= self._issuer then return nil, "issuer" end
  if not names(claims.aud, self._audience) then return nil, "audience" end
  local expires, starts, issued = claims.exp, claims.nbf, claims.iat
  if type(expires) ~= "number" or (starts ~= nil and type(starts) ~= "number")
    or (issued ~= nil and type(issued) ~= "number") then
    return nil, "claims"
  end
  local now = self._clock()
  if now - self._leeway >= expires then return nil, "expired" end
  if starts and now + self._leeway < starts then return nil, "not_yet_valid" end
  local subject, scope = claims.sub, claims.scope
  if not is_text(subject) or (scope ~= nil and type(scope) ~= "string") then return nil, "claims" end
  local scopes = {}
  for each in (scope or ""):gmatch("[^ ]+") do scopes[#scopes + 1] = each end
  return Principal({ subject = subject, scopes = scopes, claims = claims })
end

--- Verifies a token and gives the principal it stands for: `subject` from `sub`, `scopes` from the space-separated
--- `scope` (RFC 8693, section 4.2), `claims` the whole payload. `iss`, `aud`, `exp` and `sub` are required; `nbf` is
--- honoured when present.
---
--- A refused token answers nil, as the verifier of `BearerAuthentication` expects, and is logged with the reason
--- (`hecate.security.token_refused`, `informational`) and nothing of the token; nothing of a token is read as true
--- before its signature is verified. Raises `hecate.core.ArgumentError` when `token` is not a string. Does not suspend.
---
--- Complexity: time O(n), space O(n)
--- n length of the token
---@param token string
---@return hecate.security.Principal?
function JwtVerifier:verify(token)
  if type(token) ~= "string" then refuse("token must be a string, got " .. type(token), 3) end
  local principal, reason = self:_read(token)
  if reason then
    log.default():informational("security: token refused", { code = "hecate.security.token_refused", reason = reason })
  end
  return principal
end

return core.finalise(JwtVerifier)
