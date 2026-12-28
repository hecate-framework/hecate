-- The text protocol (MySQL Internals, "COM_QUERY Response"): the answer to `COM_QUERY` is an OK packet, an ERR packet, or a text
-- result set (column count, column definitions, EOF, rows, EOF). The values of a row travel as text; they are decoded here by
-- the type of their column (integers, floating-point numbers and exact decimals; the other types stay text until dates and timestamps
-- like the binary rows do; `TIME` and a zero date stay text).
global <const> require, error, math, string, tonumber, ipairs, pairs, pcall

local sql = require("hecate.sql")
local packet = require("hecate.mysql.packet")
local messages = require("hecate.mysql.messages")
local errors = require("hecate.mysql.errors")

local ProtocolViolationError = errors.ProtocolViolationError
local byte, sub, math_type = string.byte, string.sub, math.type
local read_lenenc_int = packet.read_lenenc_int
local STATUS = messages.STATUS

--- The decoding of a text result set.
---@class hecate.mysql.text
local M = {}

local INTEGER_TYPES = { [1] = true, [2] = true, [3] = true, [8] = true, [9] = true, [13] = true }
local FLOAT_TYPES = { [4] = true, [5] = true }
local DATE_TYPES = { [7] = true, [10] = true, [12] = true } -- TIMESTAMP, DATE, DATETIME
local DECIMAL_TYPES = { [0] = true, [246] = true }

local function violation(reason, message)
  return ProtocolViolationError({ message = "mysql: " .. message, context = { reason = reason } })
end

local function to_integer(text)
  local value = tonumber(text)
  if math_type(value) == "integer" then return value end
  return sql.Decimal(text) -- does not fit 64 signed bits
end

local function to_float(text)
  local value = tonumber(text)
  if value == nil then return text end
  return value + 0.0 -- the server writes a whole DOUBLE without a fraction
end

local function make_date(year, month, day) return sql.Date(year, month, day) end

local function to_temporal(type_code)
  return function(text)
    local year, month, day, rest = text:match("^(%d%d%d%d)-(%d%d)-(%d%d)(.*)$")
    if year == nil then return text end
    local ok, date = pcall(make_date, tonumber(year), tonumber(month), tonumber(day))
    if not ok then return text end -- a zero or invalid date stays text
    if type_code == 10 then return date end
    local hour, minute, second = rest:match("^ (%d%d):(%d%d):(%d%d%.?%d*)$")
    if hour == nil then return text end
    return sql.Timestamp(date, tonumber(hour), tonumber(minute), tonumber(second), 0)
  end
end

local CONVERTERS = {}
for code in pairs(INTEGER_TYPES) do CONVERTERS[code] = to_integer end
for code in pairs(FLOAT_TYPES) do CONVERTERS[code] = to_float end
for code in pairs(DECIMAL_TYPES) do CONVERTERS[code] = sql.Decimal end
for code in pairs(DATE_TYPES) do CONVERTERS[code] = to_temporal(code) end

--- Decodes the text of one value by the type code of its column. An integer that does not fit 64 signed bits (`BIGINT UNSIGNED`)
--- is an exact `sql.Decimal`.
---@param text string
---@param type_code integer
---@return any
function M.decode_value(text, type_code)
  local convert = CONVERTERS[type_code]
  if convert then return convert(text) end
  return text
end

--- Returns the decoder of the rows of a text result with these columns: it reads the row that is `data` from `pos` to `last`.
---@param definitions hecate.mysql.ColumnDefinition[]
---@return fun(data: string, pos: integer, last: integer): any[]
local function row_decoder(definitions)
  local width, converters, null = #definitions, {}, sql.NULL
  for i, definition in ipairs(definitions) do converters[i] = CONVERTERS[definition.type] or false end
  return function(data, pos, last)
    local row = {}
    for i = 1, width do
      if pos > last then error(violation("truncated", "a row ends before its value does"), 0) end
      local lead = byte(data, pos)
      if lead == 0xfb then
        row[i], pos = null, pos + 1
      else
        local length = lead
        if lead < 251 then
          pos = pos + 1
        else
          local long, after = read_lenenc_int(data, pos)
          length, pos = long --[[@as integer]], after -- only the NULL marker, handled above, gives nil
        end
        local stop = pos + length - 1
        if length < 0 or stop > last then error(violation("truncated", "a row ends before its value does"), 0) end
        local value = sub(data, pos, stop)
        local convert = converters[i]
        if convert then row[i] = convert(value) else row[i] = value end
        pos = stop + 1
      end
    end
    if pos <= last then error(violation("unexpected_packet", "a row has bytes after its last value"), 0) end
    return row
  end
end

--- Whether `payload` ends a result set: an `EOF_Packet` (`0xfe`, fewer than 9 bytes).
---@param payload string
---@return boolean
local function is_eof(payload) return payload:byte(1) == 0xfe and #payload < 9 end

--- Reads one result (an OK, or a result set) after a command that answers like `COM_QUERY` (*suspends*). A server error raises
--- the error of `hecate.mysql.errors.from_err` as soon as its packet arrives (an `ERR_Packet` ends the answer). `LOCAL INFILE` requests are refused:
--- the driver never sends a local file to a server.
---@async
---@param channel hecate.mysql.Channel
---@param binary? boolean  the rows are in the binary protocol (the answer to `COM_STMT_EXECUTE`)
---@return hecate.sql.ResultSet result
---@return integer status  the server status flags of the final packet (`MORE_RESULTS_EXISTS` announces another result)
function M.read_result(channel, binary)
  local first = channel:read_packet()
  local lead = first:byte(1)
  if lead == 0xff then error(errors.from_err(messages.parse_err(first)), 0) end
  if lead == 0x00 then
    local ok = messages.parse_ok(first)
    return sql.ResultSet({ columns = {}, rows = {}, affected = ok.affected_rows,
      last_insert_id = ok.last_insert_id ~= 0 and ok.last_insert_id or nil }), ok.status
  end
  if lead == 0xfb then error(violation("local_infile_refused", "the server asked for a local file (LOCAL INFILE), which is never sent"), 0) end
  local count = packet.read_lenenc_int(first, 1)
  if count == nil or count < 1 or count > 4096 then error(violation("unexpected_packet", "bad column count"), 0) end
  local definitions, columns = {}, {}
  for i = 1, count do
    local definition = messages.parse_column_definition(channel:read_packet())
    definitions[i] = definition
    columns[i] = { name = definition.name, type = messages.TYPE_NAMES[definition.type] }
  end
  local eof = channel:read_packet()
  if not is_eof(eof) then error(violation("unexpected_packet", "the column definitions are not followed by EOF"), 0) end
  local decode
  if binary then
    decode = require("hecate.mysql.binary").row_decoder(definitions)
  else
    decode = row_decoder(definitions)
  end
  local rows = {}
  while true do
    local data, start, last = channel:read_span()
    local lead = byte(data, start)
    if lead == 0xff then error(errors.from_err(messages.parse_err(sub(data, start, last))), 0) end
    if lead == 0xfe and last - start + 1 < 9 then
      return sql.ResultSet({ columns = columns, rows = rows }), messages.parse_eof(sub(data, start, last)).status
    end
    rows[#rows + 1] = decode(data, start, last)
  end
end

--- Reads the answer of a command and the results that follow it (`CALL` of a procedure): the first is returned, the others are
--- read and dropped so the connection stays in step. Returns the result and the final status flags.
---@async
---@param channel hecate.mysql.Channel
---@param binary? boolean
---@return hecate.sql.ResultSet
---@return integer status
function M.read_results(channel, binary)
  local result, status = M.read_result(channel, binary)
  local more = status
  while more & STATUS.MORE_RESULTS_EXISTS ~= 0 do
    local _
    _, more = M.read_result(channel, binary)
    status = more
  end
  return result, status
end

return M
