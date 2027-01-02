-- The sessions of one process, in memory (ADR 0039).
global <const> require, type, pairs, error, math, os

local core = require("hecate.core")

--- One session as a store holds it: plain data, which a store outside the process serialises.
---@class hecate.security.SessionRecord
---@field subject string
---@field scopes string[]
---@field claims table<string, any>
---@field seen_at number  last use, in seconds since the epoch
---@field expires_at number  end of its lifetime: a store may forget it from then on

--- Where `hecate.security.Sessions` keeps its sessions, under an identifier that is not the token of the cookie. The
--- four methods may suspend. `touch` must not bring back a deleted session.
---@class hecate.security.SessionStore
---@field get async fun(self, id: string): hecate.security.SessionRecord?
---@field put async fun(self, id: string, record: hecate.security.SessionRecord)
---@field touch async fun(self, id: string, seen_at: number)  sets `seen_at` of a session it holds, else does nothing
---@field delete async fun(self, id: string)

--- A store in the memory of the process: its sessions end with the process and are not seen by other processes. It
--- holds at most `limit` sessions; when full, it drops those past their lifetime, else the one that expires first.
---@class hecate.security.MemorySessionStore : hecate.security.SessionStore
---@overload fun(options?: { limit?: integer, clock?: fun(): number }): hecate.security.MemorySessionStore
local MemorySessionStore = core.class("MemorySessionStore")

--- Builds the store, of at most `limit` sessions (default 10000).
---
--- Raises `hecate.core.ArgumentError` for an unknown option, a `limit` that is not a positive integer or a `clock` that
--- is not a function.
---@param options? { limit?: integer, clock?: fun(): number }
function MemorySessionStore:init(options)
  if options == nil then options = {} end
  local function refuse(message) error(core.ArgumentError("hecate.security.MemorySessionStore: " .. message), 5) end
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if key ~= "limit" and key ~= "clock" then refuse("unknown option (valid: limit, clock)") end
  end
  local limit = options.limit or 10000
  if math.type(limit) ~= "integer" or limit < 1 then refuse("limit must be a positive integer") end
  if options.clock ~= nil and type(options.clock) ~= "function" then refuse("clock must be a function") end
  self._limit = limit
  self._clock = options.clock or os.time
  self._records = {}
  self._count = 0
end

--- Complexity: time O(1), space O(1)
---@param id string
---@return hecate.security.SessionRecord?
function MemorySessionStore:get(id)
  return self._records[id]
end

-- Makes room for one session: forgets those past their lifetime, and when there is none the one that expires first.
---@private
function MemorySessionStore:_make_room()
  local now, first, earliest = self._clock(), nil, math.huge
  for id, record in pairs(self._records) do
    if record.expires_at <= now then
      self:delete(id)
    elseif record.expires_at < earliest then
      first, earliest = id, record.expires_at
    end
  end
  if self._count >= self._limit and first then self:delete(first) end
end

--- Complexity: time O(1), space O(1); O(n) when the store is full
--- n sessions held
---@param id string
---@param record hecate.security.SessionRecord
function MemorySessionStore:put(id, record)
  if not self._records[id] then
    if self._count >= self._limit then self:_make_room() end
    self._count = self._count + 1
  end
  self._records[id] = record
end

--- Complexity: time O(1), space O(1)
---@param id string
---@param seen_at number
function MemorySessionStore:touch(id, seen_at)
  local record = self._records[id]
  if record then record.seen_at = seen_at end
end

--- Complexity: time O(1), space O(1)
---@param id string
function MemorySessionStore:delete(id)
  if self._records[id] then
    self._records[id] = nil
    self._count = self._count - 1
  end
end

return core.finalise(MemorySessionStore)
