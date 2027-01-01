-- RESP2 and RESP3 codec (https://redis.io/docs/latest/develop/reference/protocol-spec/). Pure apart from the
-- reads of `decode`, which suspend inside the `hecate.net.BufferedReader` they are given.
--
-- Mapping of a reply to Lua:
--   simple string, bulk string, verbatim string (prefix removed), big number -> string
--   integer -> integer; double -> float (inf, -inf, nan); boolean -> boolean
--   null (`_`, `$-1`, `*-1`)  -> nil at the top level, `resp.null` inside an aggregate (a Lua table cannot hold nil)
--   array, set -> list; map -> table; push (`>`) -> a `Push` (second result of `decode`: `true`)
--   error (`-`, `!`) -> a `RedisError` value (never raised here: a pipeline holds errors among its replies)
--   attribute (`|`) -> skipped: the reply that follows is returned
global <const> require, tonumber, type, pairs, math, string, table, error

local core = require("hecate.core")
local net = require("hecate.net")
local errors = require("hecate.redis.errors")

local RedisError = errors.RedisError
local ProtocolError = core.ProtocolError
local ArgumentError = core.ArgumentError

--- The RESP2 and RESP3 codec.
---@class hecate.redis.resp
---@field null hecate.redis.Null  the null of an aggregate reply
local resp = {}

--- The null of an aggregate reply (`resp.null`), a unique value that is not `nil` and not `false`.
---@class hecate.redis.Null
---@overload fun(): hecate.redis.Null
local Null = core.class("Null")
function Null:__tostring() return "redis.null" end
core.finalise(Null)
resp.null = Null()
local null = resp.null

--- A message pushed by the server outside any request (RESP3 `>`): `kind` is the first element
--- (`message`, `pmessage`, `smessage`, `subscribe`, `invalidate`, ...), `items` the whole array.
---@class hecate.redis.Push
---@field kind string
---@field items any[]
---@overload fun(kind: string, items: any[]): hecate.redis.Push
local Push = core.class("Push")
--- Creates a push message.
--- Complexity: time O(1), space O(1)
---@param kind string
---@param items any[]
function Push:init(kind, items)
  self.kind = kind
  self.items = items
end
core.finalise(Push)

local DEFAULT_LIMITS = {
  depth = 32,                     -- nesting of aggregates
  elements = 1024 * 1024,         -- elements of one aggregate, and of one whole reply
  string_bytes = 64 * 1024 * 1024, -- bytes of one string, and of the strings of one whole reply
}

local function protocol(message, context)
  error(ProtocolError({ message = "redis: " .. message, context = context }), 0)
end

--- Encodes a command as an array of bulk strings. Arguments are strings, integers or floats; a table, a boolean or
--- nil is a programmer error (`ArgumentError`).
--- Complexity: time O(n), space O(n)
--- n bytes of the arguments
---@param args any[]  the command name and its arguments
---@return string wire
function resp.encode(args)
  local n = (args --[[@as table]]).n or #args
  if n == 0 then error(ArgumentError("redis: a command needs at least its name"), 0) end
  local parts = { "*" .. n .. "\r\n" }
  for i = 1, n do
    local value = args[i]
    local kind = type(value)
    if kind == "number" then
      value = math.type(value) == "integer" and string.format("%d", value) or string.format("%.17g", value)
    elseif kind ~= "string" then
      error(ArgumentError({ message = ("redis: argument %d of the command is a %s, expected a string or a number"):format(i, kind) }), 0)
    end
    parts[#parts + 1] = "$" .. #value .. "\r\n" .. value .. "\r\n"
  end
  return table.concat(parts)
end

local function parse_integer(text, what)
  local value = text:match("^[+-]?%d+$") and math.tointeger(tonumber(text))
  -- the line is not quoted: on a malformed reply it may be a stored value
  if value == nil then protocol("invalid " .. what) end
  return value
end

-- Text of the server made safe to show: no control characters, at most `MAX_TEXT` bytes (as the SQL drivers do).
local MAX_TEXT = 512
local function clean(text) return (text:gsub("%c", ""):sub(1, MAX_TEXT)) end

local function error_reply(text)
  local kind = clean(text:match("^(%S+)") or "ERR")
  return RedisError({ message = clean(text), context = { kind = kind } })
end

-- Counts the bytes of one string against the budget of the whole reply.
local function spend(limits, length)
  limits.spent_bytes = limits.spent_bytes + length
  if limits.spent_bytes > limits.string_bytes then protocol("reply exceeds the limit of " .. limits.string_bytes .. " bytes") end
end

local read_value

local function read_aggregate(reader, count, limits, depth, into, per)
  if count > limits.elements then protocol("aggregate of " .. count .. " elements exceeds the limit") end
  limits.spent_elements = limits.spent_elements + count * per
  if limits.spent_elements > limits.elements then protocol("reply exceeds the limit of " .. limits.elements .. " elements") end
  for i = 1, count * per do
    local value = read_value(reader, limits, depth + 1)
    if value == nil then value = null end
    into[#into + 1] = value
  end
  return into
end

-- Returns the value and whether it is a push.
function read_value(reader, limits, depth)
  if depth > limits.depth then protocol("reply nested deeper than " .. limits.depth) end
  local line = reader:read_line()
  if line == nil then
    error(net.EndOfStreamError({ message = "redis: connection closed in the middle of a reply", context = { buffered = 0 } }), 0)
  end
  local tag, rest = line:sub(1, 1), line:sub(2)
  if tag == "+" or tag == "-" or tag == "(" then spend(limits, #rest) end -- the strings sent as one line
  if tag == "+" then return rest
  elseif tag == "-" then return error_reply(rest)
  elseif tag == ":" then return parse_integer(rest, "integer")
  elseif tag == "$" or tag == "=" or tag == "!" then
    local length = parse_integer(rest, "length")
    if length < 0 then
      if tag == "$" and length == -1 then return nil end
      protocol("negative length " .. length)
    end
    if length > limits.string_bytes then protocol("string of " .. length .. " bytes exceeds the limit") end
    spend(limits, length)
    local data = reader:read_exact(length + 2, limits.string_bytes + 2)
    if data:sub(-2) ~= "\r\n" then protocol("string not terminated by CRLF") end
    data = data:sub(1, length)
    if tag == "!" then return error_reply(data) end
    if tag == "=" then
      if length < 4 or data:sub(4, 4) ~= ":" then protocol("malformed verbatim string") end
      return data:sub(5)
    end
    return data
  elseif tag == "*" or tag == "~" or tag == ">" then
    local count = parse_integer(rest, "length")
    if count < 0 then
      if tag == "*" and count == -1 then return nil end
      protocol("negative length " .. count)
    end
    local list = read_aggregate(reader, count, limits, depth, {}, 1)
    if tag == ">" then
      return Push(type(list[1]) == "string" and list[1] or "", list)
    end
    return list
  elseif tag == "%" then
    local count = parse_integer(rest, "length")
    if count < 0 then protocol("negative length " .. count) end
    local flat = read_aggregate(reader, count, limits, depth, {}, 2)
    local map = {}
    for i = 1, #flat, 2 do
      local key = flat[i]
      if key ~= key then protocol("a NaN map key") end
      map[key] = flat[i + 1]
    end
    return map
  elseif tag == "|" then
    local count = parse_integer(rest, "length")
    if count < 0 then protocol("negative length " .. count) end
    read_aggregate(reader, count, limits, depth, {}, 2)
    return read_value(reader, limits, depth + 1)
  elseif tag == "_" then return nil
  elseif tag == "#" then
    if rest == "t" then return true elseif rest == "f" then return false end
    protocol("invalid boolean")
  elseif tag == "," then
    if rest == "inf" or rest == "+inf" then return math.huge
    elseif rest == "-inf" then return -math.huge
    elseif rest == "nan" or rest == "-nan" then return 0 / 0 end
    local number = tonumber(rest)
    if number == nil or rest:find("^%s") or rest:find("^0[xX]") then protocol("invalid double") end
    return number + 0.0
  elseif tag == "(" then
    if not rest:match("^[+-]?%d+$") then protocol("invalid big number") end
    return rest
  end
  protocol(("unknown reply type %q"):format(tag))
end

--- Reads one reply (*suspends*). Returns the value and `true` when it is a push message.
--- Raises `ProtocolError` on malformed input and `net.EndOfStreamError` when the stream ends inside a reply.
--- Complexity: time O(m), space O(m)
--- m size of the reply, bytes and elements
---@async
---@param reader hecate.net.BufferedReader
---@param limits? { depth?: integer, elements?: integer, string_bytes?: integer }
---@return any value
---@return boolean? is_push
function resp.decode(reader, limits)
  local effective = {}
  for key, default in pairs(DEFAULT_LIMITS) do effective[key] = limits and limits[key] or default end
  effective.spent_elements, effective.spent_bytes = 0, 0
  local value = read_value(reader, effective, 1)
  if core.is_instance_of(value, Push) then return value, true end
  return value
end

return resp
