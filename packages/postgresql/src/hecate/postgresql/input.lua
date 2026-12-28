-- The receiving side of a session: the bytes from the server, and the bulk decoding of `DataRow` messages. A result set is
-- thousands of consecutive `DataRow` messages; reading each through `messages.read` costs two locked reads, a cursor and a list
-- of values per row. `Input` keeps the received bytes itself, so that every complete row already in the buffer is decoded in one
-- loop, straight into its values, by one decoder per attribute. It serves `messages.read` for every other message.
global <const> require, error, string, ipairs, table, pcall

local core = require("hecate.core")
local net = require("hecate.net")
local codecs = require("hecate.postgresql.codecs")
local errors = require("hecate.postgresql.errors")

local unpack = string.unpack
local ProtocolViolationError = errors.ProtocolViolationError

local DATA_ROW = ("D"):byte()

local function violation(reason, message, context)
  local c = context or {}
  c.tag, c.reason = "D", reason
  error(ProtocolViolationError({ message = "postgresql: " .. message, context = c }), 0)
end

--- The buffered input of one session. Not safe for concurrent use: the connection's mutex serialises its readers.
---@class hecate.postgresql.Input
---@overload fun(reader: hecate.net.BufferedReader): hecate.postgresql.Input
local Input = core.class("Input")

---@param reader hecate.net.BufferedReader
function Input:init(reader)
  -- `_data` from `_pos` holds the first unconsumed bytes, `_parts` (`_extra` bytes) those received after them.
  self._reader, self._data, self._pos, self._parts, self._extra = reader, "", 1, {}, 0
end

--- Number of bytes received and not yet consumed.
---@return integer
function Input:buffered() return #self._data - self._pos + 1 + self._extra + self._reader:buffered() end

--- Receives until at least `count` bytes are unconsumed in `_data` (*suspends*). The chunks are kept in the object as they
--- arrive, so nothing is lost when the wait is cancelled; they are joined once, when there are enough.
---@async
---@param count integer
---@private
function Input:_require(count)
  local have = #self._data - self._pos + 1
  if have >= count then return end
  local parts = self._parts
  have = have + self._extra
  while have < count do
    local chunk = self._reader:read_some()
    if chunk == nil then
      error(net.EndOfStreamError({
        message = "postgresql: the stream ended before the message was complete",
        context = { wanted = count, buffered = have },
      }), 0)
    end
    parts[#parts + 1] = chunk
    self._extra = self._extra + #chunk
    have = have + #chunk
  end
  self._data = self._data:sub(self._pos) .. table.concat(parts)
  self._pos, self._parts, self._extra = 1, {}, 0
end

--- Removes and returns the next `count` bytes (*suspends*). A `count` above `limit` raises `hecate.core.ProtocolError`.
---@async
---@param count integer
---@param limit? integer
---@return string
function Input:read_exact(count, limit)
  if limit ~= nil and count > limit then
    error(core.ProtocolError({
      message = ("postgresql: a message of %d bytes, more than the limit of %d"):format(count, limit),
      context = { limit = limit, wanted = count },
    }), 0)
  end
  self:_require(count)
  local data, pos = self._data, self._pos
  self._pos = pos + count
  -- A consumed buffer is released at once, whatever its size.
  if self._pos > #data then self._data, self._pos = "", 1 end
  return data:sub(pos, pos + count - 1)
end

--- Decodes the consecutive `DataRow` messages at the head of the stream into `current.rows` (*suspends*), and returns at the
--- first message of another type, which it leaves unconsumed. `current.fields` and `current.formats` give the decoders.
---
--- A value its decoder refuses does not stop the reading, so that the session stays in step with the server: the first such
--- error is kept in `current.failure`, to be raised once the reply is complete, and the later rows are not decoded. A
--- malformed message raises at once.
---@async
---@param current table  the result being received
---@param state table  the state of the exchange (`max_rows`, `row_count`)
---@param max_size? integer  the largest message body accepted
function Input:read_rows(current, state, max_size)
  local fields = current.fields
  local width = #fields
  local decoders = current.decoders
  if not decoders then
    decoders = {}
    for i, field in ipairs(fields) do decoders[i] = codecs.decoder(field.type_oid, current.formats[i] or 0) end
    current.decoders = decoders
  end
  local rows = current.rows
  local count = #rows
  local max_rows = state.max_rows
  local limit = max_size or 0x3fffffff
  -- The row being decoded, read by the handler of a refused value: its last byte and the attribute in its decoder.
  local stop, attribute = 0, nil
  -- Decodes (or, after a refused value, skips) every complete row of the buffer, without suspending.
  local function scan(data)
    local pos, size = self._pos, #data
    while pos + 4 <= size and data:byte(pos) == DATA_ROW do
      local length = unpack(">I4", data, pos + 1)
      stop = pos + length
      if stop > size then break end
      if length < 6 or length - 4 > limit then violation("length", "a DataRow has an invalid length") end
      if unpack(">I2", data, pos + 5) ~= width then
        violation("row_width", "a DataRow does not match its RowDescription")
      end
      if max_rows then
        state.row_count = (state.row_count or 0) + 1
        if state.row_count > max_rows then violation("max_rows", "a result exceeds max_rows", { max_rows = max_rows }) end
      end
      local row = {}
      local at = pos + 7
      for i = 1, width do
        if at + 3 > stop then violation("short", "a DataRow is shorter than its values") end
        local n = unpack(">i4", data, at)
        at = at + 4
        if n == -1 then
          row[i] = codecs.NULL
        else
          if n < 0 or at + n - 1 > stop then violation("short", "a DataRow is shorter than its values") end
          if not current.failure then
            attribute = i
            row[i] = decoders[i](data, at, n)
            attribute = nil
          end
          at = at + n
        end
      end
      if at ~= stop + 1 then violation("trailing", "a DataRow has trailing bytes") end
      if not current.failure then
        count = count + 1
        rows[count] = row
      end
      pos = stop + 1
      self._pos = pos
    end
  end
  while true do
    self:_require(5)
    local data = self._data
    local ok, failure = pcall(scan, data)
    if not ok then
      if not attribute then error(failure, 0) end
      current.failure = codecs.decode_failure(fields[attribute].type_oid, failure)
      self._pos, attribute = stop + 1, nil
    else
      local pos, size = self._pos, #data
      if pos + 4 <= size then
        if data:byte(pos) ~= DATA_ROW then return end
        local length = unpack(">I4", data, pos + 1)
        if length < 6 or length - 4 > limit then violation("length", "a DataRow has an invalid length") end
        self:_require(length + 1)
      end
    end
  end
end

return core.finalise(Input)
