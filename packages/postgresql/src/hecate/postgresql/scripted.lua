-- A scripted in-memory byte stream for tests: the unit tests of the driver run without a server by playing the
-- server's side of a session on it. It implements `hecate.net.Stream`; the bytes the driver writes are recorded, the bytes the
-- "server" sends are queued by the test (or produced by a responder when the driver writes).
global <const> require, type, error, table, string, math, ipairs

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

--- Options of a `ScriptedStream`.
---@class hecate.postgresql.ScriptedStreamOptions
---@field replies? string[]  bytes the server sends, in order, available from the start
---@field responder? fun(written: string, stream: hecate.postgresql.ScriptedStream): string|nil  called after each write; the bytes returned are queued
---@field chunk_size? integer  deliver the incoming bytes in pieces of at most this size (exercises messages split across reads)
---@field wait? boolean  a read with nothing queued waits for bytes (to be pushed by another computation) instead of seeing the end of the stream

--- A stream that plays the server of a PostgreSQL session.
---@class hecate.postgresql.ScriptedStream : hecate.net.Stream
---@field writes string[]  every write, in order
---@field closed boolean
---@overload fun(options?: hecate.postgresql.ScriptedStreamOptions): hecate.postgresql.ScriptedStream
local ScriptedStream = core.class("ScriptedStream", nil, { implements = { net.Stream } })

---@param options? hecate.postgresql.ScriptedStreamOptions
function ScriptedStream:init(options)
  options = options or {}
  self._incoming, self._responder, self._chunk, self._wait = {}, options.responder, options.chunk_size, options.wait == true
  self.writes, self.closed = {}, false
  for _, bytes in ipairs(options.replies or {}) do self:push(bytes) end
end

--- Queues bytes the server sends.
---@param bytes string
function ScriptedStream:push(bytes)
  if self._chunk then
    for i = 1, #bytes, self._chunk do self._incoming[#self._incoming + 1] = bytes:sub(i, i + self._chunk - 1) end
  elseif #bytes > 0 then
    self._incoming[#self._incoming + 1] = bytes
  end
end

---@async
---@param max? integer
---@return string?
function ScriptedStream:read(max)
  while #self._incoming == 0 do
    if self.closed then error(core.StateError("postgresql.ScriptedStream: read on a closed stream"), 0) end
    if not self._wait then return nil end
    reactor.sleep(0.001)
  end
  local chunk = self._incoming[1]
  if max and #chunk > max then
    self._incoming[1] = chunk:sub(max + 1)
    return chunk:sub(1, max)
  end
  table.remove(self._incoming, 1)
  return chunk
end

---@async
---@param data string
function ScriptedStream:write(data)
  if self.closed then error(core.StateError("postgresql.ScriptedStream: write on a closed stream"), 0) end
  self.writes[#self.writes + 1] = data
  if self._responder then
    local reply = self._responder(data, self)
    if reply then self:push(reply) end
  end
end

--- Everything written so far, joined.
---@return string
function ScriptedStream:written() return table.concat(self.writes) end

--- Closes the stream: later reads and writes raise.
function ScriptedStream:close() self.closed = true end
function ScriptedStream:__close() self.closed = true end

---@return boolean
function ScriptedStream:is_closed() return self.closed end

return core.finalise(ScriptedStream)
