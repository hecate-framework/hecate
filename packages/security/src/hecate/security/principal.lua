-- The identity a request was authenticated as (ADR 0039).
global <const> require, type, pairs, ipairs, error

local core = require("hecate.core")

---@class hecate.security.PrincipalFields
---@field subject string  identifier of the authenticated party, non-empty
---@field scopes? string[]  the scopes granted to it (default none)
---@field claims? table<string, any>  further statements about it (default none)

--- The identity a request was authenticated as.
---@class hecate.security.Principal
---@field subject string
---@field scopes string[]
---@field claims table<string, any>
---@overload fun(fields: hecate.security.PrincipalFields): hecate.security.Principal
local Principal = core.class("Principal")

local FIELDS = { subject = true, scopes = true, claims = true }

---@param message string
local function refuse(message)
  error(core.ArgumentError("hecate.security.Principal: " .. message), 4)
end

--- Builds a principal.
---
--- Raises `hecate.core.ArgumentError` for an unknown field, a `subject` that is not a non-empty string, `scopes` that
--- are not a list of strings or `claims` that are not a table.
---@param fields hecate.security.PrincipalFields
function Principal:init(fields)
  if type(fields) ~= "table" then refuse("a principal is built from a table of fields, got " .. type(fields)) end
  for key in pairs(fields) do
    if not FIELDS[key] then refuse("unknown field (valid: subject, scopes, claims)") end
  end
  if type(fields.subject) ~= "string" or fields.subject == "" then refuse("subject must be a non-empty string") end
  if fields.scopes ~= nil and type(fields.scopes) ~= "table" then refuse("scopes must be a list of strings") end
  if fields.claims ~= nil and type(fields.claims) ~= "table" then refuse("claims must be a table") end
  local scopes = {}
  for index, scope in ipairs(fields.scopes or {}) do
    if type(scope) ~= "string" then refuse("scopes must be a list of strings") end
    scopes[index] = scope
  end
  self.subject = fields.subject
  self.scopes = scopes
  self.claims = fields.claims or {}
end

--- Tells whether the principal was granted a scope.
---
--- Complexity: time O(n), space O(1)
--- n number of scopes of the principal
---@param scope string
---@return boolean
function Principal:has_scope(scope)
  for _, granted in ipairs(self.scopes) do
    if granted == scope then return true end
  end
  return false
end

return core.finalise(Principal)
