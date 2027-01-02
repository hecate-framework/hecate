-- Server-side sessions, named by a random token in a cookie (ADR 0039, OWASP ASVS V7).
global <const> require, type, pairs, error, math, os, pcall

local core = require("hecate.core")
local http = require("hecate.http")
local utils = require("luasodium.utils")
local randombytes = require("luasodium.randombytes")
local sha256 = require("luasodium.crypto_hash")
local Principal = require("hecate.security.principal")

-- 256 random bits, which base64url without padding writes in 43 characters.
local TOKEN_BYTES <const> = 32
local TOKEN_LENGTH <const> = 43

-- A use is recorded at most once in this number of seconds, so that a busy session is not written at each request; a
-- quarter of the idle timeout when that is shorter.
local TOUCH <const> = 60

---@class hecate.security.SessionsOptions
---@field store hecate.security.SessionStore
---@field idle_timeout? number  seconds without a request after which a session ends (default 1800)
---@field lifetime? number  seconds after its start at which a session ends, used or not (default 43200, 12 hours)
---@field cookie_name? string  (default `__Host-session`)
---@field same_site? "Lax"|"Strict"  (default `Lax`)
---@field clock? fun(): number  the time in seconds since the epoch (default `os.time`)

--- The sessions of an application: starts them, reads the one of a request and ends them. The cookie holds a random
--- token and nothing else; it is `Secure`, `HttpOnly`, of path `/` and without `Domain`.
---@class hecate.security.Sessions
---@field private _store hecate.security.SessionStore
---@field private _idle number
---@field private _lifetime number
---@field private _name string
---@field private _same_site "Lax"|"Strict"
---@field private _clock fun(): number
---@overload fun(options: hecate.security.SessionsOptions): hecate.security.Sessions
local Sessions = core.class("Sessions")

local OPTIONS = { store = true, idle_timeout = true, lifetime = true, cookie_name = true, same_site = true, clock = true }

---@param message string
---@param level? integer
local function refuse(message, level)
  error(core.ArgumentError("hecate.security.Sessions: " .. message), level or 4)
end

---@param value any
---@param default number
---@param name string
---@return number
local function duration(value, default, name)
  if value == nil then return default end
  -- The comparison is false for a NaN too.
  if type(value) ~= "number" or not (value > 0) then refuse(name .. " must be a positive number of seconds", 5) end
  return value
end

---@param bytes string
---@return string
local function hexadecimal(bytes) return (utils.sodium_bin2hex(bytes)) end

--- Builds the sessions.
---
--- Raises `hecate.core.ArgumentError` for an unknown option, a `store` without the methods `get`, `put`, `touch` and
--- `delete`, a duration that is not positive, a `cookie_name` that is not a token, another `same_site` or a `clock`
--- that is not a function.
---@param options hecate.security.SessionsOptions
function Sessions:init(options)
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then
      refuse("unknown option (valid: store, idle_timeout, lifetime, cookie_name, same_site, clock)")
    end
  end
  local store = options.store
  if type(store) ~= "table" or not (store.get and store.put and store.touch and store.delete) then
    refuse("store must have the methods get, put, touch and delete")
  end
  if options.same_site ~= nil and options.same_site ~= "Lax" and options.same_site ~= "Strict" then
    refuse('same_site must be "Lax" or "Strict"')
  end
  if options.clock ~= nil and type(options.clock) ~= "function" then refuse("clock must be a function") end
  self._store = store
  self._idle = duration(options.idle_timeout, 1800, "idle_timeout")
  self._lifetime = duration(options.lifetime, 43200, "lifetime")
  self._name = options.cookie_name or "__Host-session"
  self._same_site = options.same_site or "Lax"
  self._clock = options.clock or os.time
  -- Refuses a name that is not a token now, not at the first login.
  if not pcall(self._cookie, self, "") then refuse("cookie_name must be a token (RFC 6265)") end
end

---@private
---@param value string
---@param max_age? integer
---@return hecate.http.SetCookie
function Sessions:_cookie(value, max_age)
  return http.SetCookie({
    name = self._name, value = value, max_age = max_age,
    path = "/", secure = true, http_only = true, same_site = self._same_site,
  })
end

-- The identifier in the store of the session a request names, or nil. The store holds the SHA-256 of the token, so that
-- reading the store does not give a usable cookie.
---@private
---@param request hecate.http.Request
---@return string?
function Sessions:_id(request)
  local token = request:cookies()[self._name]
  if not token or #token ~= TOKEN_LENGTH then return nil end
  return hexadecimal(sha256.crypto_hash_sha256(token))
end

--- The principal of the session of a request, or nil when it has none or an ended one.
---
--- Complexity: time O(n), space O(n), besides the store
--- n length of the `Cookie` fields
---@async
---@param request hecate.http.Request
---@return hecate.security.Principal?
function Sessions:principal(request)
  local id = self:_id(request)
  if not id then return nil end
  local record = self._store:get(id)
  if not record then return nil end
  local now = self._clock()
  if now >= record.expires_at or now - record.seen_at >= self._idle then
    self._store:delete(id)
    return nil
  end
  if now - record.seen_at >= math.min(TOUCH, self._idle / 4) then self._store:touch(id, now) end
  return Principal({ subject = record.subject, scopes = record.scopes, claims = record.claims })
end

--- Starts a session for a principal the application has just authenticated, and ends the one the request came with
--- (a session never changes of principal). Returns the cookie to set on the response.
---
--- Complexity: time O(n), space O(n), besides the store
--- n size of the principal and of the `Cookie` fields
---@async
---@param request hecate.http.Request
---@param principal hecate.security.Principal
---@return hecate.http.SetCookie
function Sessions:start(request, principal)
  if not core.is_instance_of(principal, Principal) then
    refuse("start expects a Principal, got " .. type(principal), 3)
  end
  local previous = self:_id(request)
  if previous then self._store:delete(previous) end
  local token = utils.sodium_bin2base64(randombytes.randombytes_buf(TOKEN_BYTES),
    utils.sodium_base64_VARIANT_URLSAFE_NO_PADDING)
  local now = self._clock()
  self._store:put(hexadecimal(sha256.crypto_hash_sha256(token)), {
    subject = principal.subject, scopes = principal.scopes, claims = principal.claims,
    seen_at = now, expires_at = now + self._lifetime,
  })
  return self:_cookie(token)
end

--- Ends the session of a request, if it has one, and returns the cookie that removes it from the client.
---
--- Complexity: time O(n), space O(n), besides the store
--- n length of the `Cookie` fields
---@async
---@param request hecate.http.Request
---@return hecate.http.SetCookie
function Sessions:finish(request)
  local id = self:_id(request)
  if id then self._store:delete(id) end
  return self:_cookie("", 0)
end

return core.finalise(Sessions)
