-- Parameters: how a value of `hecate.sql` is written for SQLite, which has no date, decimal or UUID type: a typed value is
-- bound as text, in the form that the affinity of the declared types of `hecate.sql.dialect.sqlite` keeps or converts.
global <const> require, type, error, math

local core = require("hecate.core")
local sql = require("hecate.sql")

--- How parameters are written.
---@class hecate.sqlite.codecs
local M = {}

-- The most significant digits a 64-bit float gives back unchanged (IEEE 754): a `NUMERIC` column stores a fraction as one.
local EXACT_DIGITS <const> = 15

local function bad(message) error(core.ArgumentError("sqlite: " .. message), 0) end

local function decimal(value)
  local whole, fraction = value.text:match("^%-?(%d+)%.?(%d*)$")
  local digits = (whole .. fraction:gsub("0+$", "")):gsub("^0+", "")
  if #digits > EXACT_DIGITS then
    bad("SQLite has no exact decimal type: a decimal of more than 15 significant digits cannot be bound (bind a string "
      .. "to store it as text)")
  end
  return value.text
end

local function timestamp(value)
  if value.offset ~= 0 then bad("a timestamp with an offset from UTC cannot be bound: convert it to UTC first") end
  local seconds = math.floor(value.second)
  -- a fraction that rounds up to a whole second stays below it
  local micro = math.min(math.floor((value.second - seconds) * 1000000 + 0.5), 999999)
  local date = value.date
  local text = ("%04d-%02d-%02d %02d:%02d:%02d"):format(date.year, date.month, date.day, value.hour, value.minute, seconds)
  if micro ~= 0 then text = text .. (".%06d"):format(micro) end
  return text
end

--- The value the native module binds for `value`: `Date`, `Timestamp` (in UTC), `Decimal` (at most 15 significant digits)
--- and `Uuid` as their text, anything else as it is (the module refuses what it cannot bind).
---
--- Raises `hecate.core.ArgumentError` for an array, a timestamp with an offset or a decimal that SQLite cannot hold.
--- Complexity: time O(n), space O(n)
--- n length of the written value
---@param value any
---@return any
function M.encode(value)
  if type(value) ~= "table" or value == sql.NULL then return value end
  if core.is_instance_of(value, sql.Timestamp) then return timestamp(value) end
  if core.is_instance_of(value, sql.Decimal) then return decimal(value) end
  if core.is_instance_of(value, sql.Date) or core.is_instance_of(value, sql.Uuid) then return ("%s"):format(value) end
  if core.is_instance_of(value, sql.Array) then bad("cannot bind an array: arrays exist only in PostgreSQL") end
  return value
end

return M
