-- The `WWW-Authenticate` challenge of the Bearer scheme (RFC 6750, section 3) and the checks of its quoted values.
global <const> type, table

local challenge = {}

--- Tells whether a value is a realm that a quoted string carries without escaping: visible ASCII and spaces, no `"`
--- and no backslash.
---@param value any
---@return boolean
function challenge.is_realm(value)
  return type(value) == "string" and not value:find("[^\32-\126]") and not value:find('["\\]')
end

--- Tells whether a value is a scope token of RFC 6750, section 3: as a realm, without spaces and not empty.
---@param value any
---@return boolean
function challenge.is_scope(value)
  return challenge.is_realm(value) and value ~= "" and not value:find(" ", 1, true)
end

--- The value of the challenge.
---@param realm? string
---@param code? string  the `error` attribute
---@param scope? string  the `scope` attribute
---@return string
function challenge.bearer(realm, code, scope)
  local attributes = {}
  if realm then attributes[#attributes + 1] = 'realm="' .. realm .. '"' end
  if code then attributes[#attributes + 1] = 'error="' .. code .. '"' end
  if scope then attributes[#attributes + 1] = 'scope="' .. scope .. '"' end
  if #attributes == 0 then return "Bearer" end
  return "Bearer " .. table.concat(attributes, ", ")
end

return challenge
