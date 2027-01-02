-- The sessions of one process, in memory (ADR 0039).
global <const> require, type, pairs, next, error, math, os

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

---@class hecate.security.MemorySessionStoreOptions
---@field max_sessions? integer  most sessions held (default 10000)
---@field max_sessions_per_subject? integer  most sessions of one subject (default 10)
---@field clock? fun(): number  the time in seconds since the epoch (default `os.time`)

--- A store in the memory of the process: its sessions end with the process and are not seen by other processes. It
--- holds at most `max_sessions` sessions, and `max_sessions_per_subject` of one subject, so that one account cannot push the others out.
--- Beyond that it drops the least recently used session (of the subject, or of all once those past their lifetime are
--- gone).
---@class hecate.security.MemorySessionStore : hecate.security.SessionStore
---@overload fun(options?: hecate.security.MemorySessionStoreOptions): hecate.security.MemorySessionStore
local MemorySessionStore = core.class("MemorySessionStore")

--- Builds the store, of at most `max_sessions` sessions (default 10000) and `max_sessions_per_subject` of one subject (default 10).
---
--- Raises `hecate.core.ArgumentError` for an unknown option, a `max_sessions` or `max_sessions_per_subject` that is not a positive integer or a `clock` that
--- is not a function.
---@param options? hecate.security.MemorySessionStoreOptions
function MemorySessionStore:init(options)
  if options == nil then options = {} end
  local function refuse(message) error(core.ArgumentError("hecate.security.MemorySessionStore: " .. message), 5) end
  if type(options) ~= "table" then refuse("options must be a table, got " .. type(options)) end
  for key in pairs(options) do
    if key ~= "max_sessions" and key ~= "max_sessions_per_subject" and key ~= "clock" then
      refuse("unknown option (valid: max_sessions, max_sessions_per_subject, clock)")
    end
  end
  local limit = options.max_sessions or 10000
  if math.type(limit) ~= "integer" or limit < 1 then refuse("max_sessions must be a positive integer") end
  local per_subject = options.max_sessions_per_subject or 10
  if math.type(per_subject) ~= "integer" or per_subject < 1 then refuse("max_sessions_per_subject must be a positive integer") end
  if options.clock ~= nil and type(options.clock) ~= "function" then refuse("clock must be a function") end
  self._limit = limit
  self._clock = options.clock or os.time
  self._records = {}
  self._count = 0
  self._per_subject = per_subject
  self._subjects = {} -- subject to the set of its identifiers
end

--- Complexity: time O(1), space O(1)
---@param id string
---@return hecate.security.SessionRecord?
function MemorySessionStore:get(id)
  return self._records[id]
end

-- The identifier of the least recently used session among `ids`, and how many there are.
---@private
---@param ids table<string, any>
---@return string?
---@return integer
function MemorySessionStore:_oldest(ids)
  local oldest, seen, count = nil, math.huge, 0
  for id in pairs(ids) do
    local record = self._records[id]
    count = count + 1
    if record.seen_at < seen then oldest, seen = id, record.seen_at end
  end
  return oldest, count
end

-- Makes room for one session: forgets those past their lifetime, and when there is none the least recently used, which
-- is where the sessions past their idle timeout are.
---@private
function MemorySessionStore:_make_room()
  local now = self._clock()
  for id, record in pairs(self._records) do
    if record.expires_at <= now then self:delete(id) end
  end
  if self._count >= self._limit then
    local oldest = self:_oldest(self._records)
    if oldest then self:delete(oldest) end
  end
end

--- Complexity: time O(k), space O(1); O(n) when the store is full
--- k sessions of the subject
--- n sessions held
---@param id string
---@param record hecate.security.SessionRecord
function MemorySessionStore:put(id, record)
  self:delete(id)
  local oldest, count = self:_oldest(self._subjects[record.subject] or {})
  if count >= self._per_subject and oldest then self:delete(oldest) end
  if self._count >= self._limit then self:_make_room() end
  local ids = self._subjects[record.subject] or {}
  ids[id] = true
  self._subjects[record.subject] = ids
  self._records[id] = record
  self._count = self._count + 1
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
  local record = self._records[id]
  if not record then return end
  self._records[id] = nil
  self._count = self._count - 1
  local ids = self._subjects[record.subject]
  ids[id] = nil
  if next(ids) == nil then self._subjects[record.subject] = nil end
end

return core.finalise(MemorySessionStore)
