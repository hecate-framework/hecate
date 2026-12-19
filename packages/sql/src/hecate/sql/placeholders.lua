-- Uniform placeholders (`$1` positional, `:name` named) translated to the style of a driver.
global <const> require, type, error, table, math, tonumber, tostring, ipairs, pairs

local core = require("hecate.core")
local null = require("hecate.sql.null")

--- Placeholder translation and parameter binding.
---@class hecate.sql.placeholders
---@field NULL hecate.sql.Null
local M = {}

local STYLES = { dollar = true, question = true }

--- Finds the placeholders of a statement, skipping literals, quoted identifiers, comments, dollar-quoted strings and
--- the `::` cast operator. Returns the list of `{ start, stop, kind, key }`.
local function scan(text)
  local found, i, n = {}, 1, #text
  while i <= n do
    local c = text:sub(i, i)
    local two = text:sub(i, i + 1)
    if c == "'" or c == '"' or c == "`" then
      local j = i + 1
      while j <= n do
        local d = text:sub(j, j)
        if d == c then
          if text:sub(j + 1, j + 1) == c then j = j + 2 else break end
        elseif d == "\\" and c == "'" then
          j = j + 2
        else
          j = j + 1
        end
      end
      i = j + 1
    elseif two == "--" then
      i = (text:find("\n", i, true) or n) + 1
    elseif two == "/*" then
      local _, stop = text:find("*/", i + 2, true)
      i = (stop or n) + 1
    elseif c == "$" then
      local tag = text:match("^%$([%a_][%w_]*)%$", i) or text:match("^%$()%$", i) and ""
      if tag then
        local open = "$" .. tag .. "$"
        local _, stop = text:find(open, i + #open, true)
        i = (stop or n) + 1
      else
        local digits = text:match("^%$(%d+)", i)
        if digits then
          found[#found + 1] = { i, i + #digits, "positional", math.tointeger(tonumber(digits)) }
          i = i + #digits + 1
        else
          i = i + 1
        end
      end
    elseif c == ":" then
      if two == "::" then
        i = i + 2
      else
        local name = text:match("^:([%a_][%w_]*)", i)
        if name then
          found[#found + 1] = { i, i + #name, "named", name }
          i = i + #name + 1
        else
          i = i + 1
        end
      end
    else
      i = i + 1
    end
  end
  return found
end

--- Translates the uniform placeholders of a statement to the style of a driver.
---
--- A statement uses either positional placeholders (`$1`, `$2`, ...) or named ones (`:name`), never both. The
--- `dollar` style (PostgreSQL) numbers the parameters, and a named parameter used twice keeps one number; the
--- `question` style (MySQL, SQLite) writes `?` for each use, so a parameter used twice appears twice in the order.
--- The returned `order` tells which parameter each driver-side position takes, for `bind`.
---
--- Raises `hecate.core.ArgumentError` for an unknown style or a statement that mixes the two kinds.
---@param text string  the statement
---@param style "dollar"|"question"
---@return string text  the statement in the driver's style
---@return (integer|string)[] order  parameter keys: positions for a `dollar` statement are `1..n`
function M.translate_placeholders(text, style)
  if type(text) ~= "string" then
    error(core.ArgumentError("sql.translate_placeholders: the statement must be a string"), 2)
  end
  if not STYLES[style] then
    error(core.ArgumentError("sql.translate_placeholders: unknown style " .. tostring(style)
      .. " (expected dollar or question)"), 2)
  end
  local found = scan(text)
  local kind
  for _, p in ipairs(found) do
    if kind and kind ~= p[3] then
      error(core.ArgumentError("sql: a statement cannot mix positional ($n) and named (:name) placeholders"), 2)
    end
    kind = p[3]
  end
  local out, order, last, numbers, next_number = {}, {}, 1, {}, 1
  for _, p in ipairs(found) do
    local start, stop, pkind, key = p[1], p[2], p[3], p[4]
    out[#out + 1] = text:sub(last, start - 1)
    if style == "question" then
      out[#out + 1] = "?"
      order[#order + 1] = key
    elseif pkind == "positional" then
      out[#out + 1] = text:sub(start, stop)
      order[key] = key
    else
      local number = numbers[key]
      if not number then
        number = next_number
        next_number = next_number + 1
        numbers[key] = number
        order[number] = key
      end
      out[#out + 1] = "$" .. number
    end
    last = stop + 1
  end
  out[#out + 1] = text:sub(last)
  if style == "dollar" and kind == "positional" then
    -- Fill the order with 1..max so that the list is a sequence.
    local max = 0
    for k in pairs(order) do if k > max then max = k end end
    for k = 1, max do order[k] = order[k] or k end
  end
  return table.concat(out), order
end

--- Builds the list of parameters a driver sends, from the `order` of `translate_placeholders` and the values the
--- caller gave (a list for positional placeholders, a table of names for named ones).
---
--- Raises `hecate.core.ArgumentError` when a parameter has no value. `sql.NULL` is a value; `nil` is not.
---@param order (integer|string)[]
---@param values table
---@return any[] parameters
function M.bind(order, values)
  local list = {}
  for position, key in ipairs(order) do
    local value = values[key]
    if value == nil then
      error(core.ArgumentError("sql: no value for parameter " .. (type(key) == "number" and "$" or ":")
        .. tostring(key) .. " (use sql.NULL to bind NULL)"), 2)
    end
    list[position] = value
  end
  return list
end

M.NULL = null

return M
