-- The packet layer of the MySQL client/server protocol (MySQL Internals, "MySQL Packets"; "Basic Data Types"): the 4-byte packet
-- header (3-byte little-endian payload length, 1-byte sequence id), the splitting of payloads of 16 MiB - 1 bytes or more, and
-- the length-encoded integers and strings. Every decoder checks its bounds: a malformed value raises `ProtocolViolationError`.
global <const> require, error, math, string, table

local core = require("hecate.core")
local sql = require("hecate.sql")
local errors = require("hecate.mysql.errors")

local ProtocolViolationError = errors.ProtocolViolationError
local pack, unpack = string.pack, string.unpack

--- The packet codec and the packet channel.
---@class hecate.mysql.packet
local M = {}

--- The largest payload of one packet: 2^24 - 1. A payload of exactly this size is followed by another packet (possibly empty).
M.MAX_PAYLOAD = 0xffffff
--- The default limit on a reassembled payload, in bytes (64 MiB).
M.DEFAULT_MAX_PACKET = 64 * 1024 * 1024

-- The bytes asked of the stream at a time.
local CHUNK = 64 * 1024

local function violation(reason, message)
  return ProtocolViolationError({ message = "mysql: " .. message, context = { reason = reason } })
end

local function need(data, pos, count)
  if pos < 1 or pos + count - 1 > #data then error(violation("truncated", "a packet ends before its value does"), 0) end
end

--- Encodes a length-encoded integer (a value below 251 is one byte; then `0xfc` + 2, `0xfd` + 3, `0xfe` + 8 bytes, little-endian).
---@param value integer  non-negative
---@return string
function M.lenenc_int(value)
  if math.type(value) ~= "integer" or value < 0 then error(core.ArgumentError("mysql.packet: a length-encoded integer is a non-negative integer"), 2) end
  if value < 251 then return string.char(value) end
  if value < 0x10000 then return pack("<BI2", 0xfc, value) end
  if value < 0x1000000 then return pack("<BI3", 0xfd, value) end
  return pack("<Bi8", 0xfe, value)
end

--- Decodes a length-encoded integer at `pos`. The marker `0xfb` is the NULL of a text-protocol row: it gives `nil`. The marker
--- `0xff` is not an integer (it starts an `ERR_Packet`). An 8-byte value above 2^63 - 1 wraps (Lua integers are signed).
---@param data string
---@param pos integer
---@return integer|nil value
---@return integer next  the position after the value
function M.read_lenenc_int(data, pos)
  need(data, pos, 1)
  local first = data:byte(pos)
  if first < 251 then return first, pos + 1 end
  if first == 0xfb then return nil, pos + 1 end
  if first == 0xfc then need(data, pos, 3); return (unpack("<I2", data, pos + 1)), pos + 3 end
  if first == 0xfd then need(data, pos, 4); return (unpack("<I3", data, pos + 1)), pos + 4 end
  if first == 0xfe then need(data, pos, 9); return (unpack("<i8", data, pos + 1)), pos + 9 end
  error(violation("bad_handshake", "0xff is not a length-encoded integer"), 0)
end

--- Encodes a length-encoded string.
---@param text string
---@return string
function M.lenenc_string(text) return M.lenenc_int(#text) .. text end

--- Decodes a length-encoded string at `pos` (`nil` for the NULL marker `0xfb`).
---@param data string
---@param pos integer
---@return string|nil value
---@return integer next
function M.read_lenenc_string(data, pos)
  local length, after = M.read_lenenc_int(data, pos)
  if length == nil then return nil, after end
  if length < 0 then error(violation("truncated", "a string length is out of range"), 0) end
  need(data, after, length)
  return data:sub(after, after + length - 1), after + length
end

--- Reads a NUL-terminated string at `pos`. With `optional_terminator`, a string that runs to the end of the data is accepted
--- (older servers omit the NUL after the plugin name).
---@param data string
---@param pos integer
---@param optional_terminator? boolean
---@return string value
---@return integer next
function M.read_nul_string(data, pos, optional_terminator)
  local stop = data:find("\0", pos, true)
  if not stop then
    if optional_terminator and pos <= #data + 1 then return data:sub(pos), #data + 1 end
    error(violation("truncated", "a string has no terminator"), 0)
  end
  return data:sub(pos, stop - 1), stop + 1
end

--- Reads `count` bytes at `pos`.
---@param data string
---@param pos integer
---@param count integer
---@return string value
---@return integer next
function M.read_bytes(data, pos, count)
  need(data, pos, count)
  return data:sub(pos, pos + count - 1), pos + count
end

--- Reads a fixed-size little-endian unsigned integer of 1, 2, 3, 4 or 8 bytes at `pos`.
---@param data string
---@param pos integer
---@param size integer
---@return integer value
---@return integer next
function M.read_uint(data, pos, size)
  need(data, pos, size)
  return (unpack("<I" .. size, data, pos)), pos + size
end

--- Frames `payload` as packets starting at sequence id `sequence`: a payload of `MAX_PAYLOAD` bytes or more is split, and a
--- payload whose size is a multiple of `MAX_PAYLOAD` ends with an empty packet. Returns the bytes and the next sequence id.
---@param payload string
---@param sequence integer
---@return string bytes
---@return integer next_sequence
function M.frame(payload, sequence)
  local parts, pos = {}, 1
  while true do
    local chunk = payload:sub(pos, pos + M.MAX_PAYLOAD - 1)
    parts[#parts + 1] = pack("<I3B", #chunk, sequence) .. chunk
    sequence = (sequence + 1) & 0xff
    pos = pos + #chunk
    if #chunk < M.MAX_PAYLOAD then break end
  end
  return table.concat(parts), sequence
end

--- Options of a `Channel`.
---@class hecate.mysql.ChannelOptions
---@field max_packet_size? integer  limit on a reassembled payload (default `DEFAULT_MAX_PACKET`)

--- The packets of one connection, over a stream: it numbers them (the sequence id restarts at 0 with each command and counts on
--- through the handshake, including the TLS request), reassembles the split ones and checks every header.
---@class hecate.mysql.Channel
---@field private _stream hecate.net.Stream
---@field private _buffer string  received bytes, unread from `_pos` on
---@field private _pos integer
---@field private _ahead boolean  whether the stream is read in large chunks
---@field private _sequence integer
---@overload fun(stream: hecate.net.Stream, options?: hecate.mysql.ChannelOptions): hecate.mysql.Channel
local Channel = core.class("Channel")

---@param stream hecate.net.Stream
---@param options? hecate.mysql.ChannelOptions
function Channel:init(stream, options)
  self._stream, self._buffer, self._pos, self._sequence, self._ahead = stream, "", 1, 0, false
  self._max = options and options.max_packet_size or M.DEFAULT_MAX_PACKET
end

--- Starts a new command: the next packet, sent or read, has sequence id 0.
function Channel:reset_sequence() self._sequence = 0 end

--- The sequence id of the next packet.
---@return integer
function Channel:sequence() return self._sequence end

--- Replaces the stream, after a TLS upgrade. The sequence ids continue. Bytes already read from the old stream and not yet used
--- would be bytes of the unprotected phase: they are refused.
---@param stream hecate.net.Stream
function Channel:set_stream(stream)
  if #self._buffer >= self._pos then
    error(violation("plaintext_after_tls_request", "the server sent data after the TLS request that was not part of a packet"), 0)
  end
  self._stream = stream
end

--- From now on the stream is read in large chunks, so most packets need no read at all. Until then the channel never reads past
--- the packet it was asked for: bytes received before a TLS upgrade must not be taken for protocol data. Call it once logged in.
function Channel:read_ahead() self._ahead = true end

--- Receives until `count` unread bytes are buffered.
---@async
---@private
---@param count integer
function Channel:_fill(count)
  local have = #self._buffer - self._pos + 1
  if have >= count then return end
  local parts = { self._buffer:sub(self._pos) }
  while have < count do
    local chunk = self._stream:read(self._ahead and CHUNK or count - have)
    if chunk == nil or #chunk == 0 then
      error(sql.ConnectionError({ message = "mysql: the server closed the connection", context = { reason = "connection_closed" } }), 0)
    end
    parts[#parts + 1] = chunk
    have = have + #chunk
  end
  self._buffer, self._pos = table.concat(parts), 1
end

---@async
---@private
---@param count integer
---@return string
function Channel:_read_exact(count)
  self:_fill(count)
  local pos = self._pos
  self._pos = pos + count
  return self._buffer:sub(pos, pos + count - 1)
end

--- Checks the header of a packet: its sequence id, and its size added to the `total` of the payload so far.
---@private
---@param length integer
---@param sequence integer
---@param total integer
function Channel:_accept(length, sequence, total)
  if sequence ~= self._sequence then
    error(violation("bad_sequence", ("packet sequence id %d, expected %d"):format(sequence, self._sequence)), 0)
  end
  self._sequence = (self._sequence + 1) & 0xff
  if total + length > self._max then error(violation("packet_too_large", "a packet exceeds max_packet_size"), 0) end
end

--- Reads the next payload without copying it out of the receive buffer (*suspends*): the payload is `data` from `first` to
--- `last`. Used for the rows of a result, which are decoded in place.
---@async
---@return string data
---@return integer first
---@return integer last
function Channel:read_span()
  self:_fill(4)
  local length, sequence = unpack("<I3B", self._buffer, self._pos)
  if length >= M.MAX_PAYLOAD then
    local payload = self:read_packet()
    return payload, 1, #payload
  end
  self:_accept(length, sequence, 0)
  self:_fill(4 + length)
  local first = self._pos + 4
  self._pos = first + length
  return self._buffer, first, first + length - 1
end

--- Reads the next payload, reassembling split packets and checking the sequence ids (*suspends*).
---@async
---@return string payload
function Channel:read_packet()
  local parts, total = {}, 0
  while true do
    local header = self:_read_exact(4)
    local length, sequence = unpack("<I3B", header)
    self:_accept(length, sequence, total)
    total = total + length
    parts[#parts + 1] = length > 0 and self:_read_exact(length) or ""
    if length < M.MAX_PAYLOAD then break end
  end
  return table.concat(parts)
end

--- Writes `payload` as one or more packets (*suspends*).
---@async
---@param payload string
function Channel:write_packet(payload)
  local bytes, nxt = M.frame(payload, self._sequence)
  self._sequence = nxt
  self._stream:write(bytes)
end

M.Channel = core.finalise(Channel)

return M
