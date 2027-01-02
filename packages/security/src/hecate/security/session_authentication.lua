-- Authentication with a session cookie, a filter of the kernel (ADR 0039).
global <const> require, type, pairs, ipairs, error

local core = require("hecate.core")
local kernel = require("hecate.kernel")
local Sessions = require("hecate.security.sessions")

---@class hecate.security.SessionAuthenticationOptions
---@field sessions hecate.security.Sessions
---@field optional? boolean  let a request without live session pass as anonymous (default false)
---@field trusted_origins? string[]  other origins whose unsafe requests are accepted, as `https://app.example`

--- Authenticates a request by its session cookie. A browser sends a cookie whoever wrote the page that makes the
--- request, so an unsafe request (a method other than `GET`, `HEAD` and `OPTIONS`) from another origin is refused.
---@class hecate.security.SessionAuthentication : hecate.kernel.Filter
---@overload fun(options: hecate.security.SessionAuthenticationOptions): hecate.security.SessionAuthentication
local SessionAuthentication = core.class("SessionAuthentication")

local OPTIONS = { sessions = true, optional = true, trusted_origins = true }

local SAFE <const> = { GET = true, HEAD = true, OPTIONS = true }

---@param message string
local function refuse(message)
  error(core.ArgumentError("hecate.security.SessionAuthentication: " .. message), 4)
end

--- Builds the filter.
---
--- Raises `hecate.core.ArgumentError` for an unknown option, `sessions` that are not `hecate.security.Sessions`, an
--- `optional` that is not a boolean or `trusted_origins` that are not a list of strings.
---@param options hecate.security.SessionAuthenticationOptions
function SessionAuthentication:init(options)
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then refuse("unknown option (valid: sessions, optional, trusted_origins)") end
  end
  if not core.is_instance_of(options.sessions, Sessions) then refuse("sessions must be hecate.security.Sessions") end
  if options.optional ~= nil and type(options.optional) ~= "boolean" then refuse("optional must be a boolean") end
  local origins = options.trusted_origins or {}
  if type(origins) ~= "table" then refuse("trusted_origins must be a list of origins") end
  local trusted = {}
  for _, origin in ipairs(origins) do
    if type(origin) ~= "string" then refuse("trusted_origins must be a list of origins") end
    trusted[origin:lower()] = true
  end
  self._sessions = options.sessions
  self._optional = options.optional == true
  self._trusted = trusted
end

-- Whether a request was made by a page of this origin or of a trusted one, or by a client that is not a browser: a
-- browser sends `Sec-Fetch-Site` (Fetch Metadata) or, on an unsafe request of another origin, `Origin` (RFC 6454).
---@private
---@param request hecate.kernel.Request
---@return boolean
function SessionAuthentication:_own_origin(request)
  local origin = request.fields:combined("Origin")
  if origin and self._trusted[origin:lower()] then return true end
  local site = request.fields:combined("Sec-Fetch-Site")
  if site then return site == "same-origin" or site == "none" end
  if not origin then return true end
  local authority, host = origin:match("^https?://([^/]+)$"), request.fields:combined("Host")
  return authority ~= nil and host ~= nil and authority:lower() == host:lower()
end

--- Serves the request: sets `request.principal` and calls `next`. Answers `403` to an unsafe request of another origin,
--- and `401` without a live session.
---
--- Complexity: time O(n), space O(n), besides the store and `next`
--- n length of the header fields read
---@async
---@param request hecate.kernel.Request
---@param next async fun(request: hecate.kernel.Request): any
---@return any
function SessionAuthentication:handle(request, next)
  request.principal, request.authentication = nil, nil
  if not SAFE[request.method] and not self:_own_origin(request) then error(kernel.problem.Forbidden(), 0) end
  local principal = self._sessions:principal(request)
  if principal then
    request.principal, request.authentication = principal, "session"
  elseif not self._optional then
    -- No authentication scheme is registered for cookies; RFC 9110, section 15.5.2 still requires a challenge.
    error(kernel.problem.Unauthorized({ fields = { ["WWW-Authenticate"] = "Cookie" } }), 0)
  end
  return next(request)
end

return core.finalise(SessionAuthentication)
