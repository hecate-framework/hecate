-- Authentication with a bearer token (RFC 6750), a filter of the kernel (ADR 0039).
global <const> require, type, pairs, error

local core = require("hecate.core")
local kernel = require("hecate.kernel")
local audit = require("hecate.security.internal.audit")
local challenge = require("hecate.security.internal.challenge")
local Principal = require("hecate.security.principal")

--- A request as the filters of this package see it: authentication adds the principal.
---@class hecate.kernel.Request
---@field principal hecate.security.Principal?  set by an authentication filter; nil for an anonymous request
---@field _authentication "session"?  internal: set by `SessionAuthentication`, which has no bearer challenge

--- Turns a token into the principal it stands for, or nil to refuse it. An error it raises is logged with its
--- message: do not put the token in it.
---@alias hecate.security.TokenVerifier async fun(token: string, request: hecate.kernel.Request): hecate.security.Principal?

---@class hecate.security.BearerOptions
---@field verify hecate.security.TokenVerifier
---@field realm? string  the `realm` of the challenge: visible ASCII and spaces, without `"` and backslash
---@field optional? boolean  let a request without bearer token pass as anonymous (default false)

--- Authenticates a request by the bearer token of its `Authorization` header field (RFC 6750, section 2.1). The form
--- and query methods of sections 2.2 and 2.3 are not offered.
---@class hecate.security.BearerAuthentication : hecate.kernel.Filter
---@overload fun(options: hecate.security.BearerOptions): hecate.security.BearerAuthentication
local BearerAuthentication = core.class("BearerAuthentication")

local OPTIONS = { verify = true, realm = true, optional = true }

-- token68 of RFC 9110, section 11.2 (the b64token of RFC 6750, section 2.1).
local CREDENTIAL <const> = "^[^ ]+ +([A-Za-z0-9%-._~+/]+=*)$"

---@param message string
local function refuse(message)
  error(core.ArgumentError("hecate.security.BearerAuthentication: " .. message), 4)
end

--- Builds the filter.
---
--- Raises `hecate.core.ArgumentError` for an unknown option, a `verify` that is not a function, an invalid `realm` or
--- an `optional` that is not a boolean.
---@param options hecate.security.BearerOptions
function BearerAuthentication:init(options)
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then refuse("unknown option (valid: verify, realm, optional)") end
  end
  if type(options.verify) ~= "function" then refuse("verify must be a function, got " .. type(options.verify)) end
  if options.realm ~= nil and not challenge.is_realm(options.realm) then
    refuse("realm must be visible ASCII and spaces, without a double quote or a backslash")
  end
  if options.optional ~= nil and type(options.optional) ~= "boolean" then refuse("optional must be a boolean") end
  self._verify = options.verify
  self._realm = options.realm
  self._optional = options.optional == true
end

-- A credential was presented and is refused: logged, then challenged with the same code.
---@private
---@param request hecate.kernel.Request
---@param class hecate.kernel.problem.ProblemDetails
---@param code string
function BearerAuthentication:_refuse(request, class, code)
  audit.record("warning", "authentication_refused", request, code)
  self:_challenge(class, code)
end

--- The OpenAPI Security Scheme Object of this authentication, for the `security_schemes` option of the document.
--- Declaring it protects no route: a route is protected by the filter.
---
--- Complexity: time O(1), space O(1)
---@return table
function BearerAuthentication:security_scheme()
  return { type = "http", scheme = "bearer" }
end

--- The challenge is raised as a problem, which the kernel turns into the response.
---@param class hecate.kernel.problem.ProblemDetails
---@param code? string
function BearerAuthentication:_challenge(class, code)
  error(class({ fields = { ["WWW-Authenticate"] = challenge.bearer(self._realm, code) } }), 0)
end

--- Serves the request: sets `request.principal` and calls `next`, or answers with a challenge (RFC 6750, section 3.1):
--- `401` without an error code when there is no bearer credential, `400` `invalid_request` for a malformed or
--- repeated one, `401` `invalid_token` for a token the verifier refuses.
---
--- Raises `hecate.core.StateError` when the verifier returns something that is neither a principal nor nil.
---
--- Complexity: time O(n), space O(n), besides the verifier and `next`
--- n length of the `Authorization` field
---@async
---@param request hecate.kernel.Request
---@param next async fun(request: hecate.kernel.Request): any
---@return any
function BearerAuthentication:handle(request, next)
  -- Whatever an outer filter left is not this filter's answer.
  request.principal, request._authentication = nil, nil
  local values = request.fields:get_all("authorization")
  if #values > 1 then self:_refuse(request, kernel.problem.BadRequest, "invalid_request") end
  local value = values[1]
  local scheme = value and value:match("^[^ ]*")
  if not scheme or scheme:lower() ~= "bearer" then
    if not self._optional then self:_challenge(kernel.problem.Unauthorized) end
    return next(request)
  end
  local token = value:match(CREDENTIAL)
  if not token then self:_refuse(request, kernel.problem.BadRequest, "invalid_request") end
  local principal = self._verify(token, request)
  if principal == nil then self:_refuse(request, kernel.problem.Unauthorized, "invalid_token") end
  if not core.is_instance_of(principal, Principal) then
    error(core.StateError("hecate.security.BearerAuthentication.handle: verify must return a Principal or nil, got " .. type(principal)), 0)
  end
  request.principal = principal
  return next(request)
end

return core.finalise(BearerAuthentication)
