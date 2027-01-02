-- BSON codec (bsonspec.org, version 1.1). Pure: no I/O. The mapping to Lua is that of ADR 0040:
--   double -> float; int32, int64 -> integer; string -> string; document, array -> table; boolean -> boolean;
--   null -> `bson.null`; the other types -> the value classes of `hecate.mongodb.bson.values`.
-- What a Lua table cannot say (the order of keys, an empty array, an int64 that fits in 32 bits) is kept in a
-- weak side table, so that a document read and written back keeps its types and its order.
global <const> require, type, error, pairs, next, select, math, string, table, utf8

local core = require("hecate.core")
local values = require("hecate.mongodb.bson.values")

local ArgumentError, ProtocolError = core.ArgumentError, core.ProtocolError
local class_of = core.class_of
local pack, unpack = string.pack, string.unpack
local math_type, utf8_len = math.type, utf8.len

--- The BSON codec and the values of the types that Lua lacks.
---@class hecate.mongodb.bson
---@field null table  the BSON null
---@field min_key table  the BSON min key
---@field max_key table  the BSON max key
local bson = {}

bson.null, bson.min_key, bson.max_key = values.null, values.min_key, values.max_key
bson.ObjectId, bson.Binary, bson.DateTime = values.ObjectId, values.Binary, values.DateTime
bson.Regex, bson.Timestamp, bson.Decimal128 = values.Regex, values.Timestamp, values.Decimal128
bson.Code = values.Code

local ObjectId, Binary, DateTime = values.ObjectId, values.Binary, values.DateTime
local Regex, Timestamp, Decimal128 = values.Regex, values.Timestamp, values.Decimal128
local Code, Int64 = values.Code, values.Int64
local null, min_key, max_key = values.null, values.min_key, values.max_key

local MAX_BYTES = 16 * 1024 * 1024 -- maxBsonObjectSize of the server
local MAX_DEPTH = 100              -- nesting limit of the server

---@class hecate.mongodb.bson.Shape
---@field kind "document"|"array"
---@field keys? string[]  documents: the keys, in order
---@field wide? table<any, boolean>  keys whose integer is written as int64

---@type table<table, hecate.mongodb.bson.Shape>
local shapes = core.weak_table()

local function refuse(message) error(ArgumentError("mongodb.bson." .. message), 0) end

--- Returns `items` (a new table by default) marked as an array, so that it is written as one even when empty.
---
--- Raises `hecate.core.ArgumentError` if `items` is not a sequence.
--- Complexity: time O(n), space O(1)
--- n number of items
---@param items? any[]
---@return any[] array  `items` itself
function bson.array(items)
  if items == nil then items = {} end
  if type(items) ~= "table" then refuse("array: expected a table") end
  local count = 0
  for _ in next, items do count = count + 1 end
  for i = 1, count do
    if items[i] == nil then refuse("array: expected a sequence, without holes or other keys") end
  end
  shapes[items] = { kind = "array" }
  return items
end

--- Returns a table from keys and values given in turn, whose keys are written in that order:
--- `bson.document("find", "users", "limit", 1)`. A command needs it, as its name is its first key.
---
--- Raises `hecate.core.ArgumentError` if the arguments are not pairs of a string key, each given once, and a value.
--- Complexity: time O(n), space O(n)
--- n number of arguments
---@param ... any  key, value, key, value, ...
---@return table<string, any> document
function bson.document(...)
  local count = select("#", ...)
  if count % 2 ~= 0 then refuse("document: expected keys and values in turn") end
  local arguments = { ... }
  local document, keys = {}, {}
  for i = 1, count, 2 do
    local key, value = arguments[i], arguments[i + 1]
    if type(key) ~= "string" or value == nil or document[key] ~= nil then
      refuse("document: expected a string key, given once, and a value other than nil at argument " .. i)
    end
    document[key] = value
    keys[#keys + 1] = key
  end
  shapes[document] = { kind = "document", keys = keys }
  return document
end

--- Returns `value` to be written as int64 whatever its size (an integer in the 32-bit range is written as int32).
---
--- Raises `hecate.core.ArgumentError` if `value` is not an integer.
--- Complexity: time O(1), space O(1)
---@param value integer
---@return hecate.mongodb.bson.Int64 int64
function bson.int64(value) return Int64(value) end

--- Whether the order of the keys of `document` is recorded (`bson.document`, `bson.decode`).
---@param document table
---@return boolean
function bson._has_order(document)
  local shape = shapes[document]
  return shape ~= nil and shape.kind == "document"
end

-- Encoding. The output is a list of parts; the length of a document is filled in once its elements are written.

---@class hecate.mongodb.bson.Writer
---@field parts string[]
---@field size integer

local function append(writer, part)
  local size = writer.size + #part
  if size > MAX_BYTES then refuse("encode: the document is larger than 16 MiB") end
  writer.size = size
  writer.parts[#writer.parts + 1] = part
end

local function check_string(text, what)
  if not utf8_len(text) then refuse("encode: " .. what .. " is not valid UTF-8 (binary data goes in bson.Binary)") end
end

local function string_payload(text)
  return pack("<i4", #text + 1) .. text .. "\0"
end

-- True for a table written as an array: marked so, or an unmarked non-empty sequence.
local function is_array(value, shape)
  if shape ~= nil then return shape.kind == "array" end
  if value[1] == nil then return false end
  local count = 0
  for _ in next, value do count = count + 1 end
  for i = 2, count do
    if value[i] == nil then refuse("encode: a table is neither a sequence nor a table with string keys") end
  end
  return true
end

-- The keys of a document in the order written: the recorded ones still present, then the others, sorted.
local function ordered_keys(value, shape)
  local keys, recorded = {}, {}
  if shape ~= nil then
    for _, key in next, shape.keys do
      if value[key] ~= nil then
        keys[#keys + 1] = key
        recorded[key] = true
      end
    end
  end
  local added = {}
  for key in next, value do
    if type(key) ~= "string" then refuse("encode: a document key is a " .. type(key) .. ", expected a string") end
    if not recorded[key] then added[#added + 1] = key end
  end
  table.sort(added)
  for _, key in next, added do keys[#keys + 1] = key end
  return keys
end

local write_table

-- Returns the type byte and the payload of a value that is not a plain table.
local function scalar(value, wide)
  local kind = type(value)
  if kind == "string" then
    check_string(value, "a string")
    return 0x02, string_payload(value)
  elseif kind == "number" then
    if math_type(value) == "float" then return 0x01, pack("<d", value) end
    if wide or value < -0x80000000 or value > 0x7fffffff then return 0x12, pack("<i8", value) end
    return 0x10, pack("<i4", value)
  elseif kind == "boolean" then
    return 0x08, value and "\1" or "\0"
  end
  if value == null then return 0x0A, "" end
  if value == min_key then return 0xFF, "" end
  if value == max_key then return 0x7F, "" end
  local class = class_of(value)
  if class == ObjectId then return 0x07, value.bytes end
  if class == DateTime then return 0x09, pack("<i8", value.milliseconds) end
  if class == Int64 then return 0x12, pack("<i8", value.value) end
  if class == Binary then
    local bytes = value.bytes
    -- subtype 2 (the old binary) repeats the length inside the data
    if value.subtype == 2 then bytes = pack("<i4", #bytes) .. bytes end
    return 0x05, pack("<i4B", #bytes, value.subtype) .. bytes
  end
  if class == Regex then return 0x0B, value.pattern .. "\0" .. value.options .. "\0" end
  if class == Code then return 0x0D, string_payload(value.source) end
  if class == Timestamp then return 0x11, pack("<I4I4", value.increment, value.seconds) end
  if class == Decimal128 then return 0x13, value.bytes end
  refuse("encode: a value of type " .. kind .. " has no BSON form")
end

local function write_element(writer, key, value, wide, depth)
  if type(value) == "table" and class_of(value) == nil then
    local shape = shapes[value]
    local as_array = is_array(value, shape)
    append(writer, (as_array and "\4" or "\3") .. key .. "\0")
    write_table(writer, value, shape, as_array, depth + 1)
  else
    local element_type, payload = scalar(value, wide)
    append(writer, string.char(element_type) .. key .. "\0")
    append(writer, payload)
  end
end

function write_table(writer, value, shape, as_array, depth)
  if depth > MAX_DEPTH then refuse("encode: more than 100 levels of nesting (or a cycle)") end
  local start = writer.size
  append(writer, "\0\0\0\0")
  local slot = #writer.parts
  local wide = shape and shape.wide
  if as_array then
    local count = 0
    for _ in next, value do count = count + 1 end
    for i = 1, count do
      local item = value[i]
      if item == nil then refuse("encode: an array has a hole or a key that is not an index") end
      write_element(writer, string.format("%d", i - 1), item, wide and wide[i], depth)
    end
  else
    for _, key in next, ordered_keys(value, shape) do
      check_string(key, "a key")
      if key:find("\0", 1, true) then refuse("encode: a key holds a zero byte") end
      write_element(writer, key, value[key], wide and wide[key], depth)
    end
  end
  append(writer, "\0")
  writer.parts[slot] = pack("<i4", writer.size - start)
end

--- Encodes a document. Its keys are written in the order of `bson.document` or of the document read, the others sorted.
---
--- Raises `hecate.core.ArgumentError` if `document` is not a table with string keys, holds a value without a BSON form,
--- nests more than 100 levels or exceeds 16 MiB.
--- Complexity: time O(n log n), space O(n)
--- n size of the document
---@param document table<string, any>
---@return string bytes
function bson.encode(document)
  if type(document) ~= "table" or class_of(document) ~= nil then refuse("encode: expected a table") end
  local shape = shapes[document]
  if is_array(document, shape) then refuse("encode: the top level is a document, not an array") end
  local writer = { parts = {}, size = 0 }
  write_table(writer, document, shape, false, 1)
  return table.concat(writer.parts)
end

-- Decoding. Every length is checked against the end of the enclosing document before anything is read.

local function malformed(message) error(ProtocolError("mongodb.bson.decode: " .. message), 0) end

local function need(position, count, last)
  if count < 0 or position + count - 1 > last then malformed("a length goes past the end of its document") end
end

local function read_int32(data, position, last)
  need(position, 4, last)
  return unpack("<i4", data, position), position + 4
end

local function read_cstring(data, position, last)
  local zero = data:find("\0", position, true)
  if zero == nil or zero > last then malformed("a name without its terminating zero") end
  local text = data:sub(position, zero - 1)
  if not utf8_len(text) then malformed("a name that is not valid UTF-8") end
  return text, zero + 1
end

local function read_string(data, position, last)
  local length
  length, position = read_int32(data, position, last)
  if length < 1 then malformed("a string of invalid length") end
  need(position, length, last)
  if data:byte(position + length - 1) ~= 0 then malformed("a string without its terminating zero") end
  local text = data:sub(position, position + length - 2)
  if not utf8_len(text) then malformed("a string that is not valid UTF-8") end
  return text, position + length
end

local function read_fixed(data, position, count, last)
  need(position, count, last)
  return data:sub(position, position + count - 1), position + count
end

local function read_binary(data, position, last)
  local length
  length, position = read_int32(data, position, last)
  if length < 0 then malformed("a binary of invalid length") end
  need(position, length + 1, last)
  local subtype = data:byte(position)
  local bytes = data:sub(position + 1, position + length)
  if subtype == 2 then
    if length < 4 or unpack("<i4", bytes) ~= length - 4 then malformed("an old binary of inconsistent length") end
    bytes = bytes:sub(5)
  end
  return Binary(bytes, subtype), position + 1 + length
end

local read_table

-- One reader per type byte: `(data, position, last, depth)` to the value and the position after it.
local READERS = {
  [0x01] = function(data, position, last)
    need(position, 8, last)
    return unpack("<d", data, position), position + 8
  end,
  [0x02] = read_string,
  [0x03] = function(data, position, last, depth) return read_table(data, position, last, false, depth + 1) end,
  [0x04] = function(data, position, last, depth) return read_table(data, position, last, true, depth + 1) end,
  [0x05] = read_binary,
  [0x07] = function(data, position, last)
    local bytes, after = read_fixed(data, position, 12, last)
    return core.instantiate_value(ObjectId, { bytes = bytes }), after
  end,
  [0x08] = function(data, position, last)
    need(position, 1, last)
    local byte = data:byte(position)
    if byte > 1 then malformed("a boolean that is neither 0 nor 1") end
    return byte == 1, position + 1
  end,
  [0x09] = function(data, position, last)
    need(position, 8, last)
    return DateTime((unpack("<i8", data, position))), position + 8
  end,
  [0x0A] = function(_, position) return null, position end,
  [0x0B] = function(data, position, last)
    local pattern, options
    pattern, position = read_cstring(data, position, last)
    options, position = read_cstring(data, position, last)
    if not options:match("^[ilmsux]*$") then malformed("a regular expression with an unknown option") end
    return Regex(pattern, options), position
  end,
  [0x0D] = function(data, position, last)
    local source, after = read_string(data, position, last)
    return Code(source), after
  end,
  [0x10] = read_int32,
  [0x11] = function(data, position, last)
    need(position, 8, last)
    local increment, seconds = unpack("<I4I4", data, position)
    return Timestamp(seconds, increment), position + 8
  end,
  [0x12] = function(data, position, last)
    need(position, 8, last)
    return unpack("<i8", data, position), position + 8
  end,
  [0x13] = function(data, position, last)
    local bytes, after = read_fixed(data, position, 16, last)
    return Decimal128(bytes), after
  end,
  [0x7F] = function(_, position) return max_key, position end,
  [0xFF] = function(_, position) return min_key, position end,
}

function read_table(data, position, last, as_array, depth)
  if depth > MAX_DEPTH then malformed("more than 100 levels of nesting") end
  local length = read_int32(data, position, last)
  if length < 5 then malformed("a document of invalid length") end
  need(position, length, last)
  local terminator = position + length - 1
  if data:byte(terminator) ~= 0 then malformed("a document without its terminating zero") end
  position = position + 4
  local result, keys, wide = {}, {}, nil
  local count = 0
  while position < terminator do
    local element_type = data:byte(position)
    local reader = READERS[element_type]
    if reader == nil then malformed(string.format("unsupported element type 0x%02x", element_type)) end
    ---@cast reader -nil
    local name
    name, position = read_cstring(data, position + 1, terminator - 1)
    local value
    value, position = reader(data, position, terminator - 1, depth)
    count = count + 1
    local key = name
    -- the names of the elements of an array are its indices: their order is what counts
    if as_array then key = count
    else
      if result[key] ~= nil then malformed("a duplicated key") end
      keys[count] = key
    end
    result[key] = value
    if element_type == 0x12 and value >= -0x80000000 and value <= 0x7fffffff then
      wide = wide or {}
      wide[key] = true
    end
  end
  shapes[result] = { kind = as_array and "array" or "document", keys = not as_array and keys or nil, wide = wide }
  return result, terminator + 1
end

--- Decodes one document, which must fill `bytes` exactly.
---
--- Raises `hecate.core.ProtocolError` if `bytes` is not a well-formed BSON document, holds a deprecated type
--- (undefined, DBPointer, symbol, code with scope), nests more than 100 levels or exceeds 16 MiB.
--- Complexity: time O(n), space O(n)
--- n number of bytes
---@param bytes string
---@return table<string, any> document
function bson.decode(bytes)
  if type(bytes) ~= "string" then refuse("decode: expected a string of bytes") end
  if #bytes > MAX_BYTES then malformed("a document larger than 16 MiB") end
  local document, after = read_table(bytes, 1, #bytes, false, 1)
  if after ~= #bytes + 1 then malformed("bytes after the end of the document") end
  return document
end

return bson
