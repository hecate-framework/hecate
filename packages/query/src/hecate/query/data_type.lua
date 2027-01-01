-- The portable data types of the database-schema definition API (OQ-176). A type is an immutable node that names no dialect:
-- the translators of `hecate.sql` map each kind to the type of their dialect (PostgreSQL, MySQL/MariaDB, SQLite, SQL Server).
-- The vocabulary is small on purpose; what it does not name is written with `query.definition.raw_definition` in a migration.
-- `query` checks only that a type is well formed (positive integers, a scale of at most the precision): it knows no maximum.
-- Each translator enforces the limits of its database and reports them in its descriptor.
global <const> require, type, math, ipairs

local core = require("hecate.core")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")

local Node, define = node.Node, node.define
local invalid = expression.invalid

--- The public constructors of this file, completed into `hecate.query.definition` by `definition.lua`.
---@class hecate.query.definition
local public = {}

local M = { public = public }

--- A data type: the domain of an attribute in a database-schema definition. It is a node (it holds no behaviour), so that
--- `tostring` and the visitor treat it like the rest of a tree. `is_data_type` is `true` on it.
---@class hecate.query.DataType : hecate.query.Node
---@field is_data_type boolean
---@overload fun(fields: table): hecate.query.DataType
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local DataType = core.value_class("DataType", Node)
DataType.is_data_type = true
core.finalise(DataType)

---@class hecate.query.IntegerType : hecate.query.DataType
---@field size string  `small` (16 bits), `normal` (32 bits) or `big` (64 bits)
local IntegerType = define("IntegerType", DataType, "integer_type", { "size" })

---@class hecate.query.DecimalType : hecate.query.DataType
---@field precision integer  the number of significant digits, at least 1
---@field scale integer  the digits after the decimal point, 0 to `precision`
local DecimalType = define("DecimalType", DataType, "decimal_type", { "precision", "scale" })

---@class hecate.query.VarcharType : hecate.query.DataType
---@field length integer  the maximum number of characters, at least 1
local VarcharType = define("VarcharType", DataType, "varchar_type", { "length" })

---@class hecate.query.TimestampType : hecate.query.DataType
---@field with_time_zone boolean
local TimestampType = define("TimestampType", DataType, "timestamp_type", { "with_time_zone" })

---@class hecate.query.ArrayType : hecate.query.DataType
---@field element hecate.query.DataType  the type of the elements
local ArrayType = define("ArrayType", DataType, "array_type", { "element" })

local TextType = define("TextType", DataType, "text_type", {})
local BooleanType = define("BooleanType", DataType, "boolean_type", {})
local BinaryType = define("BinaryType", DataType, "binary_type", {})
local DateType = define("DateType", DataType, "date_type", {})
local TimeType = define("TimeType", DataType, "time_type", {})
local UuidType = define("UuidType", DataType, "uuid_type", {})
local JsonType = define("JsonType", DataType, "json_type", {})

for _, class in ipairs({ IntegerType, DecimalType, VarcharType, TimestampType, TextType, BooleanType, BinaryType, DateType,
  TimeType, UuidType, JsonType, ArrayType }) do
  core.finalise(class)
end

local function is_integer(value) return type(value) == "number" and math.type(value) == "integer" end

--- The data types: constants for the types without parameter and two builders for the others.
---@class hecate.query.types
---@field small_integer hecate.query.DataType  16-bit integer
---@field integer hecate.query.DataType  32-bit integer
---@field big_integer hecate.query.DataType  64-bit integer
---@field text hecate.query.DataType  character string of unbounded length
---@field boolean hecate.query.DataType
---@field binary hecate.query.DataType  byte string of unbounded length
---@field date hecate.query.DataType
---@field time hecate.query.DataType  time of day, without time zone
---@field timestamp hecate.query.DataType  date and time, without time zone
---@field timestamp_with_time_zone hecate.query.DataType  an instant
---@field uuid hecate.query.DataType
---@field json hecate.query.DataType
local types = {
  small_integer = IntegerType({ size = "small" }),
  integer = IntegerType({ size = "normal" }),
  big_integer = IntegerType({ size = "big" }),
  text = TextType({}),
  boolean = BooleanType({}),
  binary = BinaryType({}),
  date = DateType({}),
  time = TimeType({}),
  timestamp = TimestampType({ with_time_zone = false }),
  timestamp_with_time_zone = TimestampType({ with_time_zone = true }),
  uuid = UuidType({}),
  json = JsonType({}),
}

--- Returns the exact decimal type of `precision` significant digits, `scale` of them after the decimal point. Only the form is
--- checked here; the translator of a database refuses a precision that the database cannot hold.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_data_type`).
--- Complexity: time O(1), space O(1)
---@param precision integer  a positive integer
---@param scale? integer  0 to `precision`; 0 when omitted
---@return hecate.query.DecimalType
function types.decimal(precision, scale)
  local operation = "query.definition.types.decimal"
  if scale == nil then scale = 0 end
  if not is_integer(precision) or precision < 1 then
    invalid(operation, "invalid_data_type", ("precision must be a positive integer, got %s"):format(node.type_name(precision)))
  end
  if not is_integer(scale) or scale < 0 or scale > precision then
    invalid(operation, "invalid_data_type", ("scale must be an integer from 0 to the precision (%d), got %s"):format(precision, node.type_name(scale)))
  end
  return DecimalType({ precision = precision, scale = scale })
end

--- Returns the character string type of at most `length` characters. Only the form is checked here; the translator of a
--- database refuses a length that the database cannot hold.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_data_type`).
--- Complexity: time O(1), space O(1)
---@param length integer  a positive integer
---@return hecate.query.VarcharType
function types.varchar(length)
  if not is_integer(length) or length < 1 then
    invalid("query.definition.types.varchar", "invalid_data_type", ("length must be a positive integer, got %s"):format(node.type_name(length)))
  end
  return VarcharType({ length = length })
end

--- Returns the array type of `element`. Arrays exist in PostgreSQL only: the translator of another database refuses it.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_data_type`).
--- Complexity: time O(1), space O(1)
---@param element hecate.query.DataType
---@return hecate.query.ArrayType
function types.array(element)
  if not core.is_instance_of(element, DataType) then
    invalid("query.definition.types.array", "invalid_data_type", "the element must be a data type, got " .. node.type_name(element))
  end
  return ArrayType({ element = element })
end

public.types = types

M.DataType = DataType
M.IntegerType = IntegerType
return M
