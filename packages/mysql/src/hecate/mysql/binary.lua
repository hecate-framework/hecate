-- The binary protocol (MySQL Internals, "Binary Protocol Resultset", "COM_STMT_EXECUTE"): the commands of a prepared statement, the
-- encoding of its parameters and the decoding of the rows it returns, by the type of their column.
global <const> require, error, type, math, tostring, string, table, ipairs, pcall

local core = require("hecate.core")
local sql = require("hecate.sql")
local packet = require("hecate.mysql.packet")
local errors = require("hecate.mysql.errors")

local ProtocolViolationError = errors.ProtocolViolationError

--- The commands and values of the binary protocol.
---@class hecate.mysql.binary
local M = {}

local UNSIGNED_FLAG = 32

local TYPE = {
  TINY = 1, SHORT = 2, LONG = 3, FLOAT = 4, DOUBLE = 5, NULL = 6, TIMESTAMP = 7, LONGLONG = 8, INT24 = 9, DATE = 10,
  TIME = 11, DATETIME = 12, YEAR = 13, NEWDECIMAL = 246, VAR_STRING = 253, DECIMAL = 0,
}
M.TYPE = TYPE

local function violation(reason, message)
  return ProtocolViolationError({ message = "mysql: " .. message, context = { reason = reason } })
end

--- `COM_STMT_PREPARE`.
---@param text string
---@return string
function M.prepare(text) return "\22" .. text end

--- `COM_STMT_CLOSE` (the server does not answer).
---@param id integer
---@return string
function M.close(id) return "\25" .. string.pack("<I4", id) end

--- `COM_STMT_RESET` of a statement.
---@param id integer
---@return string
function M.reset(id) return "\26" .. string.pack("<I4", id) end

---@class hecate.mysql.PrepareOk
---@field id integer
---@field columns integer
---@field parameters integer
---@field warnings integer

--- Decodes the first packet of the answer to `COM_STMT_PREPARE` (`COM_STMT_PREPARE_OK`).
---@param payload string
---@return hecate.mysql.PrepareOk
function M.parse_prepare_ok(payload)
  if #payload < 12 or payload:byte(1) ~= 0 then error(violation("unexpected_packet", "bad COM_STMT_PREPARE answer"), 0) end
  local id, columns, parameters, _, warnings = string.unpack("<I4I2I2BI2", payload, 2)
  return { id = id, columns = columns, parameters = parameters, warnings = warnings }
end

local function bad(message) return core.ArgumentError("mysql: " .. message) end

--- Encodes one non-NULL parameter: its type (two bytes) and its value.
---@param value any
---@return string type  two bytes: type code, unsigned flag
---@return string bytes
local function encode(value)
  local kind = type(value)
  if kind == "number" then
    if math.type(value) == "integer" then return string.pack("<BB", TYPE.LONGLONG, 0), string.pack("<i8", value) end
    return string.pack("<BB", TYPE.DOUBLE, 0), string.pack("<d", value)
  elseif kind == "boolean" then
    return string.pack("<BB", TYPE.TINY, 0), value and "\1" or "\0"
  elseif kind == "string" then
    return string.pack("<BB", TYPE.VAR_STRING, 0), packet.lenenc_string(value)
  end
  if core.is_instance_of(value, sql.Decimal) then
    return string.pack("<BB", TYPE.NEWDECIMAL, 0), packet.lenenc_string(value.text)
  elseif core.is_instance_of(value, sql.Uuid) then
    return string.pack("<BB", TYPE.VAR_STRING, 0), packet.lenenc_string(value.text)
  elseif core.is_instance_of(value, sql.Date) then
    return string.pack("<BB", TYPE.DATE, 0), string.pack("<BI2BB", 4, value.year, value.month, value.day)
  elseif core.is_instance_of(value, sql.Timestamp) then
    if value.offset ~= 0 then
      error(bad("a timestamp with an offset from UTC cannot be bound (DATETIME has no time zone): convert it to UTC first"), 0)
    end
    local seconds = math.floor(value.second)
    -- a fraction that rounds up to a whole second stays below it: 1 000 000 microseconds is not a valid value
    local micro = math.min(math.floor((value.second - seconds) * 1000000 + 0.5), 999999)
    local date = value.date
    local body
    if micro ~= 0 then
      body = string.pack("<BI2BBBBBI4", 11, date.year, date.month, date.day, value.hour, value.minute, seconds, micro)
    else
      body = string.pack("<BI2BBBBB", 7, date.year, date.month, date.day, value.hour, value.minute, seconds)
    end
    return string.pack("<BB", TYPE.DATETIME, 0), body
  end
  error(bad("cannot bind a value of type " .. kind .. " (use a number, string, boolean, Decimal, Date, Timestamp, Uuid or sql.NULL)"), 0)
end

--- `COM_STMT_EXECUTE` with `parameters` (one cursor-less execution). The count must be the one the server announced.
---@param id integer
---@param parameters any[]
---@return string
function M.execute(id, parameters)
  local head = "\23" .. string.pack("<I4BI4", id, 0, 1)
  local count = #parameters
  if count == 0 then return head end
  local bitmap, types, values = {}, {}, {}
  for i = 1, (count + 7) // 8 do bitmap[i] = 0 end
  for i = 1, count do
    local value = parameters[i]
    if value == sql.NULL then
      local byte = (i - 1) // 8 + 1
      bitmap[byte] = bitmap[byte] | (1 << ((i - 1) % 8))
      types[#types + 1] = string.pack("<BB", TYPE.NULL, 0)
    else
      local code, bytes = encode(value)
      types[#types + 1] = code
      values[#values + 1] = bytes
    end
  end
  return head .. string.char(table.unpack(bitmap)) .. "\1" .. table.concat(types) .. table.concat(values)
end

local function datetime_text(year, month, day, hour, minute, second, micro)
  local text = ("%04d-%02d-%02d %02d:%02d:%02d"):format(year, month, day, hour, minute, second)
  if micro and micro ~= 0 then text = text .. ("%06d"):format(micro) end
  return text
end

local function date_value(year, month, day)
  local ok, value = pcall(function() return sql.Date(year, month, day) end)
  if ok then return value end
  return ("%04d-%02d-%02d"):format(year, month, day) -- a zero or invalid date stays text
end

local function need(payload, pos, count)
  if pos + count - 1 > #payload then error(violation("unexpected_packet", "a binary row is truncated"), 0) end
end

local function fixed(format, size)
  return function(payload, pos)
    need(payload, pos, size)
    return string.unpack(format, payload, pos)
  end
end

local function lenenc(payload, pos)
  local value, next_pos = packet.read_lenenc_string(payload, pos)
  if value == nil then error(violation("unexpected_packet", "a binary value is NULL outside the bitmap"), 0) end
  return value, next_pos
end

local function decimal(payload, pos)
  local value, next_pos = lenenc(payload, pos)
  return sql.Decimal(value), next_pos
end

local function longlong_unsigned(payload, pos)
  need(payload, pos, 8)
  local value, next_pos = string.unpack("<i8", payload, pos)
  if value < 0 then return sql.Decimal(string.format("%u", value)), next_pos end
  return value, next_pos
end

local function temporal(code)
  return function(payload, pos)
    need(payload, pos, 1)
    local length = payload:byte(pos)
    pos = pos + 1
    if length ~= 0 and length ~= 4 and length ~= 7 and length ~= 11 then error(violation("unexpected_packet", "bad date length"), 0) end
    need(payload, pos, length)
    local year, month, day, hour, minute, second, micro = 0, 0, 0, 0, 0, 0, 0
    if length >= 4 then year, month, day = string.unpack("<I2BB", payload, pos) end
    if length >= 7 then hour, minute, second = string.unpack("<BBB", payload, pos + 4) end
    if length == 11 then micro = string.unpack("<I4", payload, pos + 7) end
    pos = pos + length
    if code == TYPE.DATE then return date_value(year, month, day), pos end
    local date = date_value(year, month, day)
    if type(date) == "string" then return datetime_text(year, month, day, hour, minute, second, micro), pos end
    return sql.Timestamp(date, hour, minute, micro ~= 0 and second + micro / 1000000 or second, 0), pos
  end
end

local function time(payload, pos)
  need(payload, pos, 1)
  local length = payload:byte(pos)
  pos = pos + 1
  if length ~= 0 and length ~= 8 and length ~= 12 then error(violation("unexpected_packet", "bad time length"), 0) end
  need(payload, pos, length)
  if length == 0 then return "00:00:00", pos end
  local negative, days, hour, minute, second = string.unpack("<BI4BBB", payload, pos)
  local text = ("%s%02d:%02d:%02d"):format(negative == 1 and "-" or "", days * 24 + hour, minute, second)
  if length == 12 then text = text .. ("%06d"):format((string.unpack("<I4", payload, pos + 8))) end
  return text, pos + length
end

--- The decoder of one value of the type `code`: it returns the value at `pos` and the next position.
---@param code integer
---@param flags integer
---@return fun(payload: string, pos: integer): any, integer
local function value_decoder(code, flags)
  local unsigned = flags & UNSIGNED_FLAG ~= 0
  if code == TYPE.TINY then
    return fixed(unsigned and "<I1" or "<i1", 1)
  elseif code == TYPE.SHORT or code == TYPE.YEAR then
    return fixed(unsigned and "<I2" or "<i2", 2)
  elseif code == TYPE.LONG or code == TYPE.INT24 then
    return fixed(unsigned and "<I4" or "<i4", 4)
  elseif code == TYPE.LONGLONG then
    return unsigned and longlong_unsigned or fixed("<i8", 8)
  elseif code == TYPE.FLOAT then
    return fixed("<f", 4)
  elseif code == TYPE.DOUBLE then
    return fixed("<d", 8)
  elseif code == TYPE.DATE or code == TYPE.DATETIME or code == TYPE.TIMESTAMP then
    return temporal(code)
  elseif code == TYPE.TIME then
    return time
  elseif code == TYPE.NEWDECIMAL or code == TYPE.DECIMAL then
    return decimal
  end
  return lenenc
end

--- Returns the decoder of the rows of a binary result with these columns: it reads the row that is `data` from `first` to
--- `last` (`0x00`, the NULL bitmap shifted by two bits, the values of the columns that are not NULL). Bytes missing or left
--- over are a protocol violation.
---@param definitions hecate.mysql.ColumnDefinition[]
---@return fun(data: string, first: integer, last: integer): any[]
function M.row_decoder(definitions)
  local count, decoders, null = #definitions, {}, sql.NULL
  for i, definition in ipairs(definitions) do decoders[i] = value_decoder(definition.type, definition.flags) end
  local bitmap_size = (count + 9) // 8
  return function(data, first, last)
    if data:byte(first) ~= 0 then error(violation("unexpected_packet", "a binary row does not start with 0x00"), 0) end
    local pos, row = first + 1 + bitmap_size, {}
    if pos - 1 > last then error(violation("unexpected_packet", "a binary row is truncated"), 0) end
    for i = 1, count do
      local bit = i + 1
      if data:byte(first + 1 + bit // 8) & (1 << (bit % 8)) ~= 0 then
        row[i] = null
      else
        row[i], pos = decoders[i](data, pos)
      end
    end
    if pos <= last then error(violation("unexpected_packet", "a binary row has bytes after its last value"), 0) end
    if pos > last + 1 then error(violation("unexpected_packet", "a binary row is truncated"), 0) end
    return row
  end
end

--- Decodes one row of a binary result set given as its own payload.
---@param payload string
---@param definitions hecate.mysql.ColumnDefinition[]
---@return any[] row  `sql.NULL` stands for NULL
function M.parse_row(payload, definitions) return M.row_decoder(definitions)(payload, 1, #payload) end

return M
