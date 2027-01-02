-- Parameters: how a value of `hecate.sql` is written for the server.
global <const> require, type, error, math

local core = require("hecate.core")
local sql = require("hecate.sql")

--- How parameters are written.
---@class hecate.mysql.codecs
local M = {}

local function bad(message) error(core.ArgumentError("mysql: " .. message), 0) end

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

--- The value the native module binds for `value`: booleans, numbers, strings and `sql.NULL` as they are; `Decimal`,
--- `Date`, `Timestamp` (in UTC) and `Uuid` as their text.
---
--- Raises `hecate.core.ArgumentError` for any other value.
--- Complexity: time O(n), space O(n)
--- n length of the written value (a string is returned as it is)
---@param value any
---@return any
function M.encode(value)
  local kind = type(value)
  if value == nil or value == sql.NULL then return sql.NULL end
  if kind == "boolean" or kind == "number" or kind == "string" then return value end
  if core.is_instance_of(value, sql.Timestamp) then return timestamp(value) end
  if core.is_instance_of(value, sql.Decimal) or core.is_instance_of(value, sql.Date) or core.is_instance_of(value, sql.Uuid) then
    return ("%s"):format(value)
  end
  if core.is_instance_of(value, sql.Array) then bad("cannot bind an array: arrays exist only in PostgreSQL") end
  bad("cannot bind a value of type " .. kind .. " (use a number, string, boolean, Decimal, Date, Timestamp, Uuid or sql.NULL)")
end

return M
