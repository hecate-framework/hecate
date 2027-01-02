-- The bounded pool of connections of a client (ADR 0040). A connection closes itself when a command is cancelled or
-- fails on the transport or the protocol (connection.lua), so a closed one is simply not kept.
global <const> require, error, pcall, ipairs, table

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local errors = require("hecate.mongodb.errors")

---@class hecate.mongodb.internal.Pool
---@overload fun(open: fun(): hecate.mongodb.Connection, max_size: integer, acquire_timeout: number): hecate.mongodb.internal.Pool
local Pool = core.class("Pool")

--- Complexity: time O(1), space O(1)
function Pool:init(open, max_size, acquire_timeout)
  self._open = open
  self._max_size = max_size
  self._acquire_timeout = acquire_timeout
  self._slots = reactor.Semaphore(max_size)
  self._idle = {}
  self._closed = false
end

local function refuse_closed(pool)
  if pool._closed then error(core.StateError("mongodb: the client is closed"), 0) end
end

--- Runs `fn(connection, ...)` on a lent connection and returns its result (*suspends*).
---
--- Raises `hecate.mongodb.PoolTimeoutError`, `hecate.core.StateError` on a closed pool, and what `fn` or the opening
--- of a connection raises.
--- Complexity: time O(1), space O(1), besides `fn`
---@async
function Pool:with(fn, ...)
  refuse_closed(self)
  local acquired, permit = pcall(reactor.deadline, self._acquire_timeout, self._slots.acquire, self._slots)
  if not acquired then
    if core.is_instance_of(permit, core.DeadlineExceededError) then
      error(errors.PoolTimeoutError({ message = "mongodb: no connection became free in time",
        context = { max_size = self._max_size } }), 0)
    end
    error(permit, 0)
  end
  local held <close> = permit
  refuse_closed(self)
  local connection = table.remove(self._idle) or self._open()
  local ok, result = pcall(fn, connection, ...)
  if not connection:is_closed() then
    if self._closed then connection:close() else self._idle[#self._idle + 1] = connection end
  end
  if not ok then error(result, 0) end
  return result
end

--- Closes the idle connections and refuses later work; a lent connection is closed when its command ends.
--- Complexity: time O(k), space O(1)
--- k number of idle connections
function Pool:close()
  self._closed = true
  local idle = self._idle
  self._idle = {}
  for _, connection in ipairs(idle) do connection:close() end
end

return core.finalise(Pool)
