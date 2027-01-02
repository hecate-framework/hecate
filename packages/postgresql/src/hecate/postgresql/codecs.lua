-- How a Lua value travels to the server as a parameter. The values the server sends are decoded by the native module
-- (ADR 0037); the native module converts a parameter to the type the server inferred, sending numbers and `bytea` in
-- binary and everything else as the text the server parses. What remains here is what only Lua knows: value classes are
-- written as their canonical text, and lists as array literals.
global <const> require, type, error, tostring, math, table, getmetatable

local core = require("hecate.core")
local sql = require("hecate.sql")

local NULL = sql.NULL
local ArgumentError = core.ArgumentError

--- Parameter encoding.
---@class hecate.postgresql.codecs
local M = {}

local function float_literal(value)
  if value ~= value then return "NaN" end
  if value == math.huge then return "Infinity" end
  if value == -math.huge then return "-Infinity" end
  return ("%.17g"):format(value)
end

local function is_list(value) return type(value) == "table" and getmetatable(value) == nil end

local function quote_element(text)
  return '"' .. text:gsub('[\\"]', "\\%0") .. '"'
end

local function array_literal(list)
  local parts = {}
  for i = 1, #list do
    local item = list[i]
    if item == NULL then
      parts[i] = "NULL"
    elseif is_list(item) or core.is_instance_of(item, sql.Array) then
      parts[i] = array_literal(item)
    elseif type(item) == "boolean" then
      parts[i] = item and "t" or "f"
    elseif math.type(item) == "integer" then
      parts[i] = ("%d"):format(item)
    elseif type(item) == "number" then
      parts[i] = float_literal(item)
    elseif type(item) == "string" then
      parts[i] = quote_element(item)
    elseif type(item) == "table" then
      parts[i] = quote_element(tostring(item))
    else
      error(ArgumentError("postgresql: an array element of type " .. type(item) .. " cannot be bound"), 0)
    end
  end
  return "{" .. table.concat(parts, ",") .. "}"
end

--- The text of a PostgreSQL array literal for a list of Lua values (nested lists for several dimensions, `sql.NULL` for
--- a NULL element).
--- Complexity: time O(n), space O(n)
--- n size of the list: elements and bytes of its strings
---@param list table
---@return string
function M.array_literal(list) return array_literal(list) end

--- The value the native module receives for a parameter: booleans, numbers and strings as they are, `sql.NULL` as it
--- is, a list or an `sql.Array` as an array literal, a value class (`Decimal`, `Date`, `Timestamp`, `Uuid`) as its canonical text.
---
--- Raises `hecate.core.ArgumentError` for a value of another type, without quoting it (OQ-111).
--- Complexity: time O(n), space O(n)
--- n size of the value
---@param value any
---@return any
function M.encode(value)
  local kind = type(value)
  if value == nil or value == NULL or kind == "boolean" or kind == "number" or kind == "string" then return value end
  if kind == "table" then
    if is_list(value) or core.is_instance_of(value, sql.Array) then return array_literal(value) end
    return tostring(value)
  end
  error(ArgumentError("postgresql: a parameter of type " .. kind .. " cannot be bound"), 0)
end

return M
