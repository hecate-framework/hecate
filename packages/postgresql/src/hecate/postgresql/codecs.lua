-- The type mapping between PostgreSQL types (by OID) and Lua values, as `hecate.sql` defines them (data-access.md,
-- "Type mapping"): integers are Lua integers (64 bits), floats numbers, `numeric` a `Decimal` (never a float), `boolean`,
-- text as strings, `bytea` as a binary string, `date`, `timestamp` and `timestamptz` as `Date` and `Timestamp`, `uuid` as
-- `Uuid`, `json` and `jsonb` as their JSON text (this package cannot depend on a JSON codec), arrays as Lua lists (nested
-- for several dimensions), NULL as `sql.NULL`. A type without codec is returned as its text. Booleans, integers, floats,
-- `bytea` and `uuid` travel in the binary format; every other type in the text format (PostgreSQL documentation,
-- "Frontend/Backend Protocol, Message Data Types and Formats").
global <const> require, type, error, tostring, tonumber, math, string, table, ipairs, pairs, pcall, getmetatable

local core = require("hecate.core")
local sql = require("hecate.sql")

local NULL = sql.NULL
local pack, unpack = string.pack, string.unpack
local ArgumentError = core.ArgumentError

--- Codecs by type OID.
---@class hecate.postgresql.codecs
local M = {}

--- The OIDs of the built-in types the driver knows (`pg_type.dat`).
M.OID = {
  bool = 16, bytea = 17, char = 18, name = 19, int8 = 20, int2 = 21, int4 = 23, text = 25, oid = 26, json = 114,
  float4 = 700, float8 = 701, unknown = 705, bpchar = 1042, varchar = 1043, date = 1082, time = 1083,
  timestamp = 1114, timestamptz = 1184, interval = 1186, timetz = 1266, numeric = 1700, uuid = 2950, jsonb = 3802,
}

---@class hecate.postgresql.Codec
---@field name string
---@field decode_text? fun(text: string): any
---@field decode_binary? fun(bytes: string): any
---@field array? integer  the OID of the array type of this type

local codecs = {}   -- oid -> codec
local arrays = {}   -- array oid -> element oid

local function passthrough(value) return value end

---@param oid integer
---@param name string
---@param decode_text? fun(text: string): any
---@param decode_binary? fun(bytes: string): any
---@param array_oid? integer
local function define(oid, name, decode_text, decode_binary, array_oid)
  codecs[oid] = { name = name, decode_text = decode_text, decode_binary = decode_binary }
  if array_oid then arrays[array_oid] = oid end
end

local function integer_text(text)
  local value = math.tointeger(tonumber(text))
  if value == nil then error(core.ProtocolError("postgresql: an integer column holds " .. "a value that is not an integer"), 0) end
  return value
end

local function float_text(text)
  if text == "NaN" then return 0 / 0 end
  if text == "Infinity" then return math.huge end
  if text == "-Infinity" then return -math.huge end
  local value = tonumber(text)
  if value == nil then error(core.ProtocolError("postgresql: a float column holds a value that is not a number"), 0) end
  return value + 0.0
end

local function exact(format, size)
  return function(bytes)
    if #bytes ~= size then error(core.ProtocolError("postgresql: a binary value has the wrong length"), 0) end
    return (unpack(format, bytes))
  end
end

local function hex_to_bytes(hex)
  return (hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end

--- `bytea` in text format: the hex form `\x...` (the default `bytea_output`) or the escape form.
local function bytea_text(text)
  if text:sub(1, 2) == "\\x" then return hex_to_bytes(text:sub(3)) end
  local out, i = {}, 1
  while i <= #text do
    local c = text:sub(i, i)
    if c ~= "\\" then
      out[#out + 1] = c
      i = i + 1
    elseif text:sub(i + 1, i + 1) == "\\" then
      out[#out + 1] = "\\"
      i = i + 2
    else
      local octal = text:match("^%d%d%d", i + 1)
      if not octal then error(core.ProtocolError("postgresql: a bytea value is malformed"), 0) end
      out[#out + 1] = string.char(tonumber(octal, 8))
      i = i + 4
    end
  end
  return table.concat(out)
end

local function uuid_binary(bytes)
  if #bytes ~= 16 then error(core.ProtocolError("postgresql: a uuid value has the wrong length"), 0) end
  local h = bytes:gsub(".", function(c) return ("%02x"):format(c:byte()) end)
  return sql.Uuid(h:sub(1, 8) .. "-" .. h:sub(9, 12) .. "-" .. h:sub(13, 16) .. "-" .. h:sub(17, 20) .. "-" .. h:sub(21))
end

-- A value the value classes cannot hold (`infinity`, a year before 1 or after 9999, a zone with seconds) is returned as its text.
local function guarded(parse)
  return function(text)
    local ok, value = pcall(parse, text)
    if ok then return value end
    return text
  end
end

local function numeric_text(text)
  if text:match("^%-?%d+%.?%d*$") and text:sub(-1) ~= "." then return sql.Decimal(text) end
  return text -- NaN, Infinity, -Infinity
end

define(16, "boolean", function(t) return t == "t" end, function(b) return b == "\1" end, 1000)
define(17, "bytea", bytea_text, passthrough, 1001)
define(18, "char", passthrough, passthrough, 1002)
define(19, "name", passthrough, passthrough, 1003)
define(20, "bigint", integer_text, exact(">i8", 8), 1016)
define(21, "smallint", integer_text, exact(">i2", 2), 1005)
define(23, "integer", integer_text, exact(">i4", 4), 1007)
define(25, "text", passthrough, passthrough, 1009)
define(26, "oid", integer_text, exact(">I4", 4), 1028)
define(114, "json", passthrough, nil, 199)
define(700, "real", float_text, exact(">f", 4), 1021)
define(701, "double precision", float_text, exact(">d", 8), 1022)
define(705, "unknown", passthrough)
define(1042, "character", passthrough, passthrough, 1014)
define(1043, "character varying", passthrough, passthrough, 1015)
define(1082, "date", guarded(sql.Date.parse), nil, 1182)
define(1083, "time", passthrough, nil, 1183)
define(1114, "timestamp", guarded(sql.Timestamp.parse), nil, 1115)
define(1184, "timestamp with time zone", guarded(sql.Timestamp.parse), nil, 1185)
define(1186, "interval", passthrough, nil, 1187)
define(1266, "time with time zone", passthrough, nil, 1270)
define(1700, "numeric", numeric_text, nil, 1231)
define(2950, "uuid", function(t) return sql.Uuid(t) end, uuid_binary, 2951)
define(3802, "jsonb", passthrough, nil, 3807)

--- The name of a type for the metadata of a result (`sql.Column.type`).
---@param oid integer
---@return string
function M.type_name(oid)
  local codec = codecs[oid]
  if codec then return codec.name end
  local element = arrays[oid]
  if element then return M.type_name(element) .. "[]" end
  return "oid:" .. tostring(oid)
end

--- The format code to ask for the values of a type: 1 (binary) when the type has a binary decoder, else 0.
---@param oid integer
---@return integer
function M.result_format(oid)
  local codec = codecs[oid]
  return (codec and codec.decode_binary) and 1 or 0
end

-- Arrays ----------------------------------------------------------------------------------------------------------

--- Parses the text of an array (`{1,2,NULL,"a,b",{3}}`, an optional `[lower:upper]=` prefix) into nested lists.
---@param text string
---@param decode fun(text: string): any  the decoder of an element
---@return table
local function parse_array(text, decode)
  local pos = 1
  if text:sub(1, 1) == "[" then
    local stop = text:find("=", 1, true)
    if not stop then error(core.ProtocolError("postgresql: an array value is malformed"), 0) end
    pos = stop + 1
  end
  local function bad() error(core.ProtocolError("postgresql: an array value is malformed"), 0) end
  local function list()
    if text:sub(pos, pos) ~= "{" then bad() end
    pos = pos + 1
    local result = {}
    if text:sub(pos, pos) == "}" then pos = pos + 1 return result end
    while true do
      local c = text:sub(pos, pos)
      if c == "{" then
        result[#result + 1] = list()
      elseif c == '"' then
        local parts = {}
        pos = pos + 1
        while true do
          local d = text:sub(pos, pos)
          if d == "" then bad() end
          if d == "\\" then
            parts[#parts + 1] = text:sub(pos + 1, pos + 1)
            pos = pos + 2
          elseif d == '"' then
            pos = pos + 1
            break
          else
            parts[#parts + 1] = d
            pos = pos + 1
          end
        end
        result[#result + 1] = decode(table.concat(parts))
      else
        local stop = text:find("[,}]", pos)
        if not stop then bad() end
        ---@cast stop integer
        local item = text:sub(pos, stop - 1)
        if item == "" then bad() end
        result[#result + 1] = item == "NULL" and NULL or decode(item)
        pos = stop
      end
      local after = text:sub(pos, pos)
      pos = pos + 1
      if after == "}" then return result end
      if after ~= "," then bad() end
    end
  end
  local value = list()
  if pos ~= #text + 1 then bad() end
  return value
end

--- The error of a value a decoder refused, as the error to raise. A decoder's own `ProtocolError` has a fixed text; any
--- other error may quote the value (OQ-111), so it is replaced.
---@param oid integer
---@param failure any
---@return any
function M.decode_failure(oid, failure)
  if core.is_instance_of(failure, core.ProtocolError) then return failure end
  return core.ProtocolError("postgresql: a value of type " .. M.type_name(oid) .. " could not be decoded")
end

--- Decodes a value received from the server.
---@param oid integer  the type OID of the attribute
---@param format integer  0 (text) or 1 (binary)
---@param raw string|false  the bytes, `false` for NULL
---@return any
function M.decode(oid, format, raw)
  if raw == false then return NULL end
  local codec = codecs[oid]
  if codec then
    if format == 1 then
      if not codec.decode_binary then error(core.ProtocolError("postgresql: a binary value of a type decoded as text"), 0) end
      return codec.decode_binary(raw)
    end
    return codec.decode_text(raw)
  end
  local element = arrays[oid]
  if element and format == 0 then
    local inner = codecs[element]
    return parse_array(raw, inner.decode_text)
  end
  return raw -- an unknown type: its text
end

--- NULL, as decoded values hold it.
M.NULL = NULL

local INTEGERS = { [21] = { ">i2", 2 }, [23] = { ">i4", 4 }, [20] = { ">i8", 8 }, [26] = { ">I4", 4 } }
local FLOATS = { [700] = { ">f", 4 }, [701] = { ">d", 8 } }
local STRINGS = { [18] = true, [19] = true, [25] = true, [114] = true, [1042] = true, [1043] = true, [3802] = true }

--- The decoder of the values of one attribute, read in place from the bytes of a `DataRow`: `decoder(data, position, length)`
--- returns what `decode` returns for those bytes (NULL excepted, which the caller handles). Fixed-width binary numbers and
--- strings are read without the intermediate copy and dispatch of `decode`.
---@param oid integer
---@param format integer  0 (text) or 1 (binary)
---@return fun(data: string, position: integer, length: integer): any
function M.decoder(oid, format)
  -- `json` and `jsonb` have no binary decoder: in the binary format they go through `decode`, which refuses them.
  if STRINGS[oid] and (format == 0 or codecs[oid].decode_binary) then
    return function(data, at, n) return data:sub(at, at + n - 1) end
  end
  local fixed = format == 1 and (INTEGERS[oid] or FLOATS[oid])
  if fixed then
    local pattern, size = fixed[1], fixed[2]
    return function(data, at, n)
      if n ~= size then error(core.ProtocolError("postgresql: a binary value has the wrong length"), 0) end
      return (unpack(pattern, data, at))
    end
  end
  return function(data, at, n) return M.decode(oid, format, data:sub(at, at + n - 1)) end
end

-- Parameters ------------------------------------------------------------------------------------------------------

local function float_literal(value)
  if value ~= value then return "NaN" end
  if value == math.huge then return "Infinity" end
  if value == -math.huge then return "-Infinity" end
  return ("%.17g"):format(value)
end

local function is_array(value) return type(value) == "table" and getmetatable(value) == nil end

local function quote_element(text)
  return '"' .. text:gsub('[\\"]', "\\%0") .. '"'
end

local function array_literal(list)
  local parts = {}
  for i = 1, #list do
    local item = list[i]
    if item == NULL then
      parts[i] = "NULL"
    elseif is_array(item) then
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

local RANGES = { [21] = { ">i2", -32768, 32767 }, [23] = { ">i4", -2147483648, 2147483647 } }

--- Encodes a parameter for the type the server inferred (`oid`, 0 when unknown). Returns the bytes (`false` for NULL) and
--- the format code (0 text, 1 binary). A value that cannot represent the type raises `ArgumentError` before anything is sent.
---@param value any
---@param oid integer
---@return string|false bytes
---@return integer format
function M.encode(value, oid)
  if value == nil or value == NULL then return false, 0 end
  local kind = type(value)
  if kind == "boolean" then
    if oid == 16 then return value and "\1" or "\0", 1 end
    return value and "t" or "f", 0
  elseif math.type(value) == "integer" then
    if oid == 20 then return pack(">i8", value), 1 end
    local range = RANGES[oid]
    if range then
      if value < range[2] or value > range[3] then
        error(ArgumentError(("postgresql: the integer does not fit the %s parameter"):format(codecs[oid].name)), 0)
      end
      return pack(range[1], value), 1
    end
    if oid == 26 then
      if value < 0 or value > 4294967295 then error(ArgumentError("postgresql: the integer does not fit an oid parameter"), 0) end
      return pack(">I4", value), 1
    end
    if oid == 701 then return pack(">d", value + 0.0), 1 end
    if oid == 700 then return pack(">f", value + 0.0), 1 end
    return ("%d"):format(value), 0
  elseif kind == "number" then
    if oid == 701 then return pack(">d", value), 1 end
    if oid == 700 then return pack(">f", value), 1 end
    if oid == 20 or oid == 21 or oid == 23 then
      local whole = math.tointeger(value)
      if whole == nil then error(ArgumentError("postgresql: a float with a fraction cannot be bound to an integer parameter"), 0) end
      return M.encode(whole, oid)
    end
    return float_literal(value), 0
  elseif kind == "string" then
    if oid == 17 then return value, 1 end
    return value, 0
  elseif kind == "table" then
    if is_array(value) then return array_literal(value), 0 end
    return tostring(value), 0 -- Decimal, Date, Timestamp, Uuid: their canonical text
  end
  error(ArgumentError("postgresql: a parameter of type " .. kind .. " cannot be bound"), 0)
end

--- The text of an array of Lua values, for tests and for callers that build SQL arrays themselves.
---@param list table
---@return string
function M.array_literal(list) return array_literal(list) end

return M
