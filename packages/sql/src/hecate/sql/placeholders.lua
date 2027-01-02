-- Uniform placeholders (`?` positional, `:name` named) translated to the style of a driver.
global <const> require, type, error, table, math, tonumber, tostring, ipairs, pairs

local core = require("hecate.core")
local null = require("hecate.sql.null")

--- Placeholder translation and parameter binding.
---@class hecate.sql.placeholders
---@field NULL hecate.sql.Null
local M = {}

local STYLES = { dollar = true, question = true }

--- Finds the placeholders of a statement, skipping literals, quoted identifiers, comments, dollar-quoted strings and
--- the `::` cast operator. Returns the list of `{ start, stop, kind, key }`: `positional` (a `?`, keyed by its rank),
--- `numbered` (a `?n` of the `question` style, keyed by `n`), `named` (a `:name`) or `escape` (a `??`, a literal `?`),
--- and whether the text holds a native `$n`. A `$1` is plain text and is never a placeholder.
---
--- A backslash escapes the next character of a `'...'` literal in the `question` style (MySQL) and, in the `dollar`
--- style (standard-conforming strings), of an `E'...'` literal only. The literal of an `ESCAPE` clause holds one
--- character and is never read with an escape, so `ESCAPE '\'` of SQLite ends where it does.
local function scan(text, style)
  local found, i, n, rank, native = {}, 1, #text, 0, false
  while i <= n do
    local c = text:sub(i, i)
    local two = text:sub(i, i + 1)
    if c == "'" or c == '"' or c == "`" then
      local j = i + 1
      local escapes = false
      if c == "'" then
        local before = text:sub(i > 16 and i - 16 or 1, i - 1)
        if style == "dollar" then
          escapes = before:find("^[Ee]$") ~= nil or before:find("[^%w_][Ee]$") ~= nil
        else
          escapes = before:find("[Ee][Ss][Cc][Aa][Pp][Ee]%s*$") == nil
        end
      end
      while j <= n do
        local d = text:sub(j, j)
        if d == c then
          if text:sub(j + 1, j + 1) == c then j = j + 2 else break end
        elseif d == "\\" and escapes then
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
        native = native or text:find("^%d", i + 1) ~= nil
        i = i + 1
      end
    elseif c == "?" then
      if two == "??" then
        found[#found + 1] = { i, i + 1, "escape" }
        i = i + 2
      else
        local digits = style == "question" and text:match("^%d+", i + 1)
        if digits then
          found[#found + 1] = { i, i + #digits, "numbered", math.tointeger(tonumber(digits)) }
          i = i + 1 + #digits
        else
          rank = rank + 1
          found[#found + 1] = { i, i, "positional", rank }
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
  return found, native
end

--- Translates the uniform placeholders of a statement to the style of a driver.
---
--- A statement uses either positional placeholders (`?`, as in `query.raw`) or named ones (`:name`), never both; `??`
--- is a literal `?` (for example the PostgreSQL JSONB operators `?`, `?|` and `?&` are written `??`, `??|` and `??&`:
--- a lone `?` is always a placeholder, even before `|` or `&`). A `$1` in the text is left untouched. The
--- `dollar` style (PostgreSQL) writes `$1`..`$n` (a named parameter used twice keeps one number); the `question`
--- style (MySQL, SQLite) writes `?` for each use, so a named parameter used twice appears twice in the order. A
--- positional value used twice is passed twice, once per `?`.
---
--- Text that a driver receives already translated is kept: in the `dollar` style, a lone `?` of a text that holds a
--- native `$n` is an operator, not a placeholder; in the `question` style, `?n` (SQLite) stays as it is and takes the
--- parameter `n`, so it may be written twice or out of order.
--- The returned `order` tells which parameter each driver-side position takes, for `bind`.
---
--- Raises `hecate.core.ArgumentError` for an unknown style, a statement that mixes two kinds or a `?n` out of range.
--- Complexity: time O(n), space O(n)
--- n length of the statement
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
  local found, native = scan(text, style)
  local kind
  for _, p in ipairs(found) do
    if p[3] == "escape" or (native and style == "dollar" and p[3] == "positional") then goto continue end
    if kind and kind ~= p[3] then
      error(core.ArgumentError("sql: a statement cannot mix positional (?) and named (:name) placeholders"), 2)
    end
    kind = p[3]
    ::continue::
  end
  local out, order, last, numbers, next_number, highest = {}, {}, 1, {}, 1, 0
  for _, p in ipairs(found) do
    local start, stop, pkind, key = p[1], p[2], p[3], p[4]
    out[#out + 1] = text:sub(last, start - 1)
    if pkind == "escape" or (native and style == "dollar" and pkind == "positional") then
      out[#out + 1] = "?"
    elseif pkind == "numbered" then
      -- SQLite accepts at most 32766 parameters; the bound also keeps `order` small for a text such as `?999999999`
      if key == nil or key < 1 or key > 32766 then
        error(core.ArgumentError("sql.translate_placeholders: a ?n placeholder is out of range"), 2)
      end
      out[#out + 1] = text:sub(start, stop)
      highest = key > highest and key or highest
    elseif style == "question" then
      out[#out + 1] = "?"
      order[#order + 1] = key
    elseif pkind == "positional" then
      out[#out + 1] = "$" .. key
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
  for position = 1, highest do order[position] = position end
  return table.concat(out), order
end

--- Builds the list of parameters a driver sends, from the `order` of `translate_placeholders` and the values the
--- caller gave (a list for positional placeholders, a table of names for named ones).
---
--- Raises `hecate.core.ArgumentError` when a parameter has no value. `sql.NULL` is a value; `nil` is not.
--- Complexity: time O(n), space O(n)
--- n number of positions in `order`
---@param order (integer|string)[]
---@param values table
---@return any[] parameters
function M.bind(order, values)
  local list = {}
  for position, key in ipairs(order) do
    local value = values[key]
    if value == nil then
      error(core.ArgumentError("sql: no value for parameter " .. (type(key) == "number" and "#" or ":")
        .. tostring(key) .. " (use sql.NULL to bind NULL)"), 2)
    end
    list[position] = value
  end
  return list
end

M.NULL = null

return M
