-- Authentication with a session cookie, a filter of the kernel (ADR 0039).
global <const> require, type, pairs, error

local core = require("hecate.core")
local audit = require("hecate.security.internal.audit")
local kernel = require("hecate.kernel")
local Sessions = require("hecate.security.sessions")

---@class hecate.security.SessionAuthenticationOptions
---@field sessions hecate.security.Sessions
---@field optional? boolean  let a request without live session pass as anonymous (default false)

--- Authenticates a request by its session cookie. A browser sends a cookie whoever wrote the page that makes the
--- request, so an unsafe request (a method other than `GET`, `HEAD` and `OPTIONS`) from another origin is refused
--- (`trusted_origins` of the sessions names the exceptions).
---@class hecate.security.SessionAuthentication : hecate.kernel.Filter
---@overload fun(options: hecate.security.SessionAuthenticationOptions): hecate.security.SessionAuthentication
local SessionAuthentication = core.class("SessionAuthentication")

local OPTIONS = { sessions = true, optional = true }

---@param message string
local function refuse(message)
  error(core.ArgumentError("hecate.security.SessionAuthentication: " .. message), 4)
end

--- Builds the filter.
---
--- Raises `hecate.core.ArgumentError` for an unknown option, `sessions` that are not `hecate.security.Sessions`, an
--- `optional` that is not a boolean.
---@param options hecate.security.SessionAuthenticationOptions
function SessionAuthentication:init(options)
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then refuse("unknown option (valid: sessions, optional)") end
  end
  if not core.is_instance_of(options.sessions, Sessions) then refuse("sessions must be hecate.security.Sessions") end
  if options.optional ~= nil and type(options.optional) ~= "boolean" then refuse("optional must be a boolean") end
  self._sessions = options.sessions
  self._optional = options.optional == true
end

--- The OpenAPI Security Scheme Object of this authentication, that of its sessions.
---
--- Complexity: time O(1), space O(1)
---@return table
function SessionAuthentication:security_scheme()
  return self._sessions:security_scheme()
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
  request.principal, request._authentication = nil, "session"
  self._sessions:check_origin(request)
  local principal = self._sessions:principal(request)
  if principal then
    request.principal = principal
  elseif not self._optional then
    if request:cookies()[self._sessions:security_scheme().name] then
      audit.record("informational", "authentication_refused", request, "no_session")
    end
    -- No authentication scheme is registered for cookies; RFC 9110, section 15.5.2 still requires a challenge.
    error(kernel.problem.Unauthorized({ fields = { ["WWW-Authenticate"] = "Cookie" } }), 0)
  end
  return next(request)
end

return core.finalise(SessionAuthentication)
