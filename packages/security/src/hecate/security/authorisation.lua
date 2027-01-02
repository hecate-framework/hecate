-- Authorisation of the authenticated principal, a filter of the kernel (ADR 0039).
global <const> require, type, pairs, ipairs, error, table

local core = require("hecate.core")
local kernel = require("hecate.kernel")
local audit = require("hecate.security.internal.audit")
local challenge = require("hecate.security.internal.challenge")
local Principal = require("hecate.security.principal")

--- Decides from the principal and the request whether to grant it. Only `true` grants.
---@alias hecate.security.Policy async fun(principal: hecate.security.Principal, request: hecate.kernel.Request): boolean

---@class hecate.security.AuthorisationOptions
---@field scopes? string[]  scopes the principal must all have
---@field policy? hecate.security.Policy  checked after the scopes
---@field realm? string  the `realm` of the challenges

--- Lets a request pass when its principal has every required scope and the policy grants it. It runs inside an
--- authentication filter, which sets the principal.
---@class hecate.security.Authorisation : hecate.kernel.Filter
---@overload fun(options: hecate.security.AuthorisationOptions): hecate.security.Authorisation
local Authorisation = core.class("Authorisation")

local OPTIONS = { scopes = true, policy = true, realm = true }

---@param message string
local function refuse(message)
  error(core.ArgumentError("hecate.security.Authorisation: " .. message), 4)
end

--- Builds the filter.
---
--- Raises `hecate.core.ArgumentError` for an unknown option, neither `scopes` nor `policy`, `scopes` that are not a
--- non-empty list of scope tokens (RFC 6750, section 3), a `policy` that is not a function or an invalid `realm`.
---@param options hecate.security.AuthorisationOptions
function Authorisation:init(options)
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if not OPTIONS[key] then refuse("unknown option (valid: scopes, policy, realm)") end
  end
  if options.scopes == nil and options.policy == nil then refuse("give scopes, a policy or both") end
  local scopes = {}
  if options.scopes ~= nil then
    if type(options.scopes) ~= "table" then refuse("scopes must be a non-empty list") end
    -- `#` and `ipairs` stop at holes: a nil in the list (a misspelled constant) would drop required scopes.
    local count = 0
    for _ in pairs(options.scopes) do count = count + 1 end
    if count == 0 then refuse("scopes must be a non-empty list") end
    for index = 1, count do
      local scope = options.scopes[index]
      if not challenge.is_scope(scope) then refuse("a scope is visible ASCII without space, double quote or backslash") end
      scopes[index] = scope
    end
  end
  if options.policy ~= nil and type(options.policy) ~= "function" then refuse("policy must be a function") end
  if options.realm ~= nil and not challenge.is_realm(options.realm) then
    refuse("realm must be visible ASCII and spaces, without a double quote or a backslash")
  end
  self._scopes = scopes
  self._scope_attribute = table.concat(scopes, " ")
  self._policy = options.policy
  self._realm = options.realm
end

--- Serves the request: calls `next`, or answers `401` without a principal, `403` `insufficient_scope` for a missing
--- scope (RFC 6750, section 3.1) and `403` when the policy does not grant.
---
--- Complexity: time O(r * n), space O(1), besides the policy and `next`
--- r number of required scopes
--- n number of scopes of the principal
---@async
---@param request hecate.kernel.Request
---@param next async fun(request: hecate.kernel.Request): any
---@return any
function Authorisation:handle(request, next)
  local principal = request.principal
  if not core.is_instance_of(principal, Principal) then
    local value = request._authentication == "session" and "Cookie" or challenge.bearer(self._realm)
    error(kernel.problem.Unauthorized({ fields = { ["WWW-Authenticate"] = value } }), 0)
  end
  ---@cast principal hecate.security.Principal
  for _, scope in ipairs(self._scopes) do
    if not principal:has_scope(scope) then
      audit.record("warning", "authorisation_refused", request, "insufficient_scope", principal.subject)
      -- The challenge of RFC 6750 speaks of a token: a session has none.
      if request._authentication == "session" then error(kernel.problem.Forbidden(), 0) end
      local value = challenge.bearer(self._realm, "insufficient_scope", self._scope_attribute)
      error(kernel.problem.Forbidden({ fields = { ["WWW-Authenticate"] = value } }), 0)
    end
  end
  if self._policy and self._policy(principal, request) ~= true then
    audit.record("warning", "authorisation_refused", request, "policy", principal.subject)
    error(kernel.problem.Forbidden(), 0)
  end
  return next(request)
end

return core.finalise(Authorisation)
