-- A copy of the data of a principal, so that a change made for one request does not reach the stored session.
global <const> require, type, pairs, getmetatable

local json = require("hecate.json")

--- Copies the tables of plain data, keeping the array and object markers of `hecate.json`; `json.null` and a table of
--- a class are kept as they are.
---
--- Complexity: time O(n), space O(n)
--- n number of values reachable
---@param value any
---@param seen? table<table, table>
---@return any
local function copy(value, seen)
  if type(value) ~= "table" or value == json.null then return value end
  if getmetatable(value) ~= nil and not (json.is_array(value) or json.is_object(value)) then return value end
  seen = seen or {}
  if seen[value] then return seen[value] end
  local result = {}
  seen[value] = result
  for key, item in pairs(value) do result[key] = copy(item, seen) end
  if json.is_array(value) then return json.array(result) end
  if json.is_object(value) then return json.object(result) end
  return result
end

return copy
