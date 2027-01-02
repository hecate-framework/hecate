-- Value classes of the type mapping shared by the drivers: Decimal, Date, Timestamp, Uuid, and the TypeMap registry.
global <const> require, error, type, tostring, tonumber, math, pairs

local core = require("hecate.core")
local query = require("hecate.query")
local NULL = require("hecate.sql.null")

--- An exact decimal number kept as its text, never as a float.
---@class hecate.sql.Decimal : hecate.query.TypedValue
---@field text string  canonical text: optional `-`, digits, optional fraction
---@overload fun(text: string|integer): hecate.sql.Decimal
local Decimal = core.value_class("Decimal", nil, { implements = { query.TypedValue } })

--- The kind of the portable data type of this value (`hecate.query.TypedValue`).
--- Complexity: time O(1), space O(1)
---@return string
function Decimal:data_type_kind() return "decimal_type" end

--- Initialises a decimal from text (`"-12.50"`) or an integer.
---
--- Raises `hecate.core.ArgumentError` for anything else, floats included.
--- Complexity: time O(n), space O(n)
--- n length of the value
---@param value string|integer
function Decimal:init(value)
  if math.type(value) == "integer" then value = tostring(value) end
  if type(value) ~= "string" or not value:match("^%-?%d+%.?%d*$") or value:sub(-1) == "." then
    error(core.ArgumentError("sql.Decimal: expected a decimal string or an integer, got a " .. type(value) .. " that is neither"), 2)
  end
  self.text = value
end

--- The text without the zeros that do not change the value (`"-01.50"` gives `"-1.5"`, `"-0"` gives `"0"`).
---@param text string  a text that `Decimal:init` accepted
---@return string
local function significant(text)
  local sign, integer, point = text:match("^(%-?)0*(%d*)()")
  local fraction = text:sub(point + 1) -- what follows the decimal point, empty without one
  -- the integer part is empty for a zero: "0" and "0.5" leave nothing before the point
  if integer == "" then integer = "0" end
  fraction = fraction:gsub("0+$", "")
  if integer == "0" and fraction == "" then return "0" end
  return sign .. integer .. (fraction == "" and "" or "." .. fraction)
end

--- Whether two decimals are the same number: `1.5` equals `1.50`, and each keeps its text.
--- Complexity: time O(n), space O(n)
--- n length of the texts
---@param other hecate.sql.Decimal
---@return boolean
function Decimal:__eq(other)
  if not core.is_instance_of(other, Decimal) then return false end
  return self.text == other.text or significant(self.text) == significant(other.text)
end

--- Renders the decimal text.
---@return string
function Decimal:__tostring() return self.text end

--- A calendar date without time zone.
---@class hecate.sql.Date : hecate.query.TypedValue
---@field year integer
---@field month integer
---@field day integer
---@overload fun(year: integer, month: integer, day: integer): hecate.sql.Date
local Date = core.value_class("Date", nil, { implements = { query.TypedValue } })

--- The kind of the portable data type of this value (`hecate.query.TypedValue`).
--- Complexity: time O(1), space O(1)
---@return string
function Date:data_type_kind() return "date_type" end

local DAYS = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }

--- Returns whether `year` is a leap year.
---@param year integer
---@return boolean
local function leap(year) return year % 4 == 0 and (year % 100 ~= 0 or year % 400 == 0) end

--- Initialises a date; raises `hecate.core.ArgumentError` when it does not exist.
--- Complexity: time O(1), space O(1)
---@param year integer
---@param month integer
---@param day integer
function Date:init(year, month, day)
  local limit = month and DAYS[month]
  if limit and month == 2 and leap(year) then limit = 29 end
  if math.type(year) ~= "integer" or math.type(month) ~= "integer" or math.type(day) ~= "integer"
      or not limit or day < 1 or day > limit then
    error(core.ArgumentError("sql.Date: invalid date (a year, a month and a day of that month, as integers)"), 2)
  end
  self.year, self.month, self.day = year, month, day
end

--- Parses `YYYY-MM-DD`.
--- Complexity: time O(n), space O(n)
--- n length of the text
---@param text string
---@return hecate.sql.Date
function Date.parse(text)
  local y, m, d = tostring(text):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then error(core.ArgumentError("sql.Date: invalid date text (expected YYYY-MM-DD)"), 2) end
  return Date(tonumber(y) // 1, tonumber(m) // 1, tonumber(d) // 1)
end

--- Renders `YYYY-MM-DD`.
---@return string
function Date:__tostring() return ("%04d-%02d-%02d"):format(self.year, self.month, self.day) end

--- A point in time with its offset from UTC, in minutes.
---@class hecate.sql.Timestamp : hecate.query.TypedValue
---@field date hecate.sql.Date
---@field hour integer
---@field minute integer
---@field second number  seconds, fraction included
---@field offset integer  minutes east of UTC (0 for UTC)
---@overload fun(date: hecate.sql.Date, hour: integer, minute: integer, second: number, offset?: integer): hecate.sql.Timestamp
local Timestamp = core.value_class("Timestamp", nil, { implements = { query.TypedValue } })

--- The kind of the portable data type of this value (`hecate.query.TypedValue`).
--- Complexity: time O(1), space O(1)
---@return string
function Timestamp:data_type_kind() return "timestamp_type" end

--- Initialises a timestamp; raises `hecate.core.ArgumentError` for out-of-range fields.
--- Complexity: time O(1), space O(1)
---@param date hecate.sql.Date
---@param hour integer
---@param minute integer
---@param second number
---@param offset? integer
function Timestamp:init(date, hour, minute, second, offset)
  offset = offset or 0
  if not core.is_instance_of(date, Date) or math.type(hour) ~= "integer" or hour < 0 or hour > 23
      or math.type(minute) ~= "integer" or minute < 0 or minute > 59
      or type(second) ~= "number" or second < 0 or second >= 61
      or math.type(offset) ~= "integer" or offset < -1439 or offset > 1439 then
    error(core.ArgumentError("sql.Timestamp: a field is out of range"), 2)
  end
  self.date, self.hour, self.minute, self.second, self.offset = date, hour, minute, second, offset
end

--- Parses `YYYY-MM-DD[T ]hh:mm:ss[.fff](Z|±hh[:mm])`; a missing zone means UTC.
--- Complexity: time O(n), space O(n)
--- n length of the text
---@param text string
---@return hecate.sql.Timestamp
function Timestamp.parse(text)
  local d, h, mi, s, zone = tostring(text):match("^(%d%d%d%d%-%d%d%-%d%d)[T ](%d%d):(%d%d):(%d%d%.?%d*)(.*)$")
  if not d then error(core.ArgumentError("sql.Timestamp: invalid text (expected YYYY-MM-DD hh:mm:ss[.fff][zone])"), 2) end
  local offset = 0
  if zone ~= "" and zone ~= "Z" then
    local sign, zh, zm = zone:match("^([+-])(%d%d):?(%d?%d?)$")
    if not sign then error(core.ArgumentError("sql.Timestamp: invalid zone (expected Z or +hh[:mm])"), 2) end
    offset = (tonumber(zh) // 1 * 60 + (tonumber(zm) or 0) // 1) * (sign == "-" and -1 or 1)
  end
  return Timestamp(Date.parse(d), tonumber(h) // 1, tonumber(mi) // 1, tonumber(s) or 0, offset)
end

--- Renders ISO 8601 / RFC 3339 text.
---@return string
function Timestamp:__tostring()
  local sec = self.second == self.second // 1 and ("%02d"):format(self.second) or ("%09.6f"):format(self.second)
  local zone = "Z"
  if self.offset ~= 0 then
    local a = self.offset < 0 and -self.offset or self.offset
    zone = ("%s%02d:%02d"):format(self.offset < 0 and "-" or "+", a // 60, a % 60)
  end
  return ("%s %02d:%02d:%s%s"):format(tostring(self.date), self.hour, self.minute, sec, zone)
end

--- A UUID (RFC 9562), held as 36 lowercase characters.
---@class hecate.sql.Uuid : hecate.query.TypedValue
---@field text string
---@overload fun(text: string): hecate.sql.Uuid
local Uuid = core.value_class("Uuid", nil, { implements = { query.TypedValue } })

--- The kind of the portable data type of this value (`hecate.query.TypedValue`).
--- Complexity: time O(1), space O(1)
---@return string
function Uuid:data_type_kind() return "uuid_type" end

--- Initialises a UUID from its canonical text (any letter case); raises `hecate.core.ArgumentError` otherwise.
--- Complexity: time O(n), space O(n)
--- n length of the value
---@param text string
function Uuid:init(text)
  if type(text) ~= "string" or not text:match("^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$") then
    error(core.ArgumentError("sql.Uuid: invalid text (expected 8-4-4-4-12 hexadecimal digits)"), 2)
  end
  self.text = text:lower()
end

--- Renders the canonical text.
---@return string
function Uuid:__tostring() return self.text end

--- An array to bind as a parameter (PostgreSQL only): an immutable copy of a sequence. An element is a boolean, a number,
--- a string, a typed value, `sql.NULL` or, for a further dimension, a list or an `Array`. Result tuples hold arrays as plain
--- lists.
---@class hecate.sql.Array : hecate.query.TypedValue
---@field count integer
---@field [integer] any
---@overload fun(items: any[], dimension?: integer): hecate.sql.Array
local Array = core.value_class("Array", nil, { implements = { query.TypedValue } })

--- The deepest nesting of arrays: the most dimensions of a PostgreSQL array.
local MAX_DIMENSIONS <const> = 6

local function invalid_array(message) error(core.ArgumentError("sql.Array: " .. message), 0) end

local function fill(array, items, dimension)
  if dimension > MAX_DIMENSIONS then invalid_array("at most 6 dimensions") end
  local count = 0
  while items[count + 1] ~= nil do count = count + 1 end
  for key in pairs(items) do
    if math.type(key) ~= "integer" or key < 1 or key > count then
      invalid_array("expected a sequence without holes (a NULL element is sql.NULL)")
    end
  end
  for index = 1, count do
    local item = items[index]
    local kind = type(item)
    if kind == "table" and core.class_of(item) == nil then
      item = Array(item, dimension + 1)
    elseif not (kind == "boolean" or kind == "number" or kind == "string" or item == NULL
        or (kind == "table" and core.class_of(item) ~= nil and core.implements(core.class_of(item), query.TypedValue))) then
      invalid_array("an element of type " .. kind .. " cannot be bound")
    end
    array[index] = item
  end
  array.count = count
end

--- Copies `items`. Raises `hecate.core.ArgumentError` for a hole, an element that cannot be bound or too many dimensions.
--- Complexity: time O(n), space O(n)
--- n number of elements, nested ones included
---@param items any[]
---@param dimension? integer  internal: the depth of the nesting
function Array:init(items, dimension)
  if type(items) ~= "table" or core.class_of(items) ~= nil then invalid_array("expected a list") end
  fill(self, items, dimension or 1)
end

--- The kind of the portable data type of this value (`hecate.query.TypedValue`).
--- Complexity: time O(1), space O(1)
---@return string
function Array:data_type_kind() return "array_type" end

--- The number of elements of the first dimension.
---@return integer
function Array:__len() return self.count end

--- Shows the number of elements only: an array holds data.
---@return string
function Array:__tostring() return ("Array(%d elements)"):format(self.count) end

--- Conversions between database types (by name) and Lua values; each driver registers its own names.
---@class hecate.sql.TypeMap
---@overload fun(): hecate.sql.TypeMap
local TypeMap = core.class("TypeMap")

--- Initialises an empty map.
--- Complexity: time O(1), space O(1)
function TypeMap:init() self._decoders, self._encoders = {}, {} end

--- Registers the decoder of a database type name (`fun(raw): any`); see `register_encoder` for parameters.
--- Complexity: time O(1), space O(1)
---@param type_name string
---@param decode fun(raw: any): any
---@return hecate.sql.TypeMap self
function TypeMap:register(type_name, decode)
  self._decoders[type_name] = decode
  return self
end

--- Registers how a Lua class is encoded as a parameter.
--- Complexity: time O(1), space O(1)
---@param class any
---@param encode fun(value: any): any
---@return hecate.sql.TypeMap self
function TypeMap:register_encoder(class, encode)
  self._encoders[class] = encode
  return self
end

--- Decodes a raw value of the named type; `sql.NULL` and unknown types pass through unchanged.
--- Complexity: time O(1), space O(1)
---@param type_name string|nil
---@param raw any
---@return any
function TypeMap:decode(type_name, raw)
  local decoder = type_name and self._decoders[type_name]
  if decoder and raw ~= nil and raw ~= NULL then return decoder(raw) end
  return raw
end

--- Encodes a parameter: value-class instances registered here are converted, everything else passes through.
--- Complexity: time O(k), space O(1)
--- k number of encoders registered
---@param value any
---@return any
function TypeMap:encode(value)
  if type(value) == "table" then
    for class, encode in pairs(self._encoders) do
      if core.is_instance_of(value, class) then return encode(value) end
    end
  end
  return value
end

for _, class in pairs({ Decimal, Date, Timestamp, Uuid, Array, TypeMap }) do core.finalise(class) end

return { Decimal = Decimal, Date = Date, Timestamp = Timestamp, Uuid = Uuid, Array = Array, TypeMap = TypeMap }
