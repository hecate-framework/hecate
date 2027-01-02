-- A bounded pool of connections (data-access.md, "hecate.sql - interfaces"): acquisition deadline, health check on
-- lending, maximum lifetime and idle time, reset on return, and safety against cancellation: a connection whose
-- user was cancelled or failed with something other than a database error is discarded, never lent again.
global <const> require, type, error, pcall, math, table, ipairs, pairs

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local errors = require("hecate.sql.errors")

--- A pool of connections of one driver. A connection is lent by `acquire` and given back by `release`, or lent for
--- the duration of a function by `with`. The pool never holds more than `max_size` connections, lent or idle.
---@class hecate.sql.Pool
---@field private _connect fun(): hecate.sql.Connection  a closure: the URL holds a password, no field does (CWE-532)
---@field private _max_size integer
---@field private _acquire_timeout? number
---@field private _max_lifetime? number
---@field private _max_idle_time? number
---@field private _health_check? fun(connection: hecate.sql.Connection): boolean
---@field private _slots hecate.reactor.Semaphore
---@field private _idle { connection: hecate.sql.Connection, created: number, idle_since: number }[]
---@field private _lent table<hecate.sql.Connection, { permit: hecate.reactor.Permit, created: number }>
---@field private _closed boolean
---@field private _stats { opened: integer, discarded: integer }
---@overload fun(options: hecate.sql.PoolOptions): hecate.sql.Pool
local Pool = core.class("Pool")

--- Options of `Pool`.
---@class hecate.sql.PoolOptions
---@field driver hecate.sql.Driver  opens the connections
---@field url string|table  what `driver:connect` receives
---@field max_size? integer  most connections, lent and idle together (default 10)
---@field acquire_timeout? number  seconds `acquire` waits for a connection (default 30; 0 or less is refused)
---@field max_lifetime? number  seconds after which a connection is closed when it is given back or lent (default none)
---@field max_idle_time? number  seconds an idle connection is kept (default none)
---@field health_check? fun(connection: hecate.sql.Connection): boolean  run on an idle connection before it is
---lent; false or a failure discards it (default: `connection:ping()` when the driver provides one, else none)

local function positive(options, name, default, integer)
  local value = options[name]
  if value == nil then return default end
  if type(value) ~= "number" or value <= 0 or (integer and math.type(value) ~= "integer") then
    error(core.ArgumentError(("sql.Pool: %s must be a positive %s"):format(name, integer and "integer" or "number")), 3)
  end
  return value
end

--- Creates the pool. No connection is opened before the first `acquire`.
---
--- Raises `hecate.core.ArgumentError` for a missing driver or url, or an option that is not a positive number.
--- Complexity: time O(1), space O(1)
---@param options hecate.sql.PoolOptions
function Pool:init(options)
  if type(options) ~= "table" or options.driver == nil or options.url == nil then
    error(core.ArgumentError("sql.Pool: driver and url are required"), 2)
  end
  local driver, target = options.driver, options.url
  self._connect = function() return driver:connect(target) end
  self._max_size = positive(options, "max_size", 10, true)
  self._acquire_timeout = positive(options, "acquire_timeout", 30)
  self._max_lifetime = positive(options, "max_lifetime")
  self._max_idle_time = positive(options, "max_idle_time")
  self._health_check = options.health_check
  self._slots = reactor.Semaphore(self._max_size)
  self._idle, self._lent, self._closed = {}, {}, false
  self._stats = { opened = 0, discarded = 0 }
end

local function close_quietly(connection)
  pcall(connection.close, connection)
end

function Pool:_discard(connection)
  self._stats.discarded = self._stats.discarded + 1
  close_quietly(connection)
end

--- Whether an idle entry can still be lent: not too old, not idle too long, and healthy.
function Pool:_usable(entry)
  local now = reactor.now()
  if self._max_lifetime and now - entry.created >= self._max_lifetime then return false end
  if self._max_idle_time and now - entry.idle_since >= self._max_idle_time then return false end
  local check = self._health_check
  if check == nil and entry.connection.ping then check = entry.connection.ping end
  if check then
    -- a check that hangs (a dead link) must not outlast the wait that the caller accepted
    local ok, healthy = pcall(reactor.deadline, self._acquire_timeout, check, entry.connection)
    return ok and healthy ~= false
  end
  return true
end

--- Lends a connection: an idle one that passes the checks, else a new one. Give it back with `release`.
---
--- Raises `hecate.sql.PoolTimeoutError` when no connection is available before the acquisition timeout,
--- `hecate.core.StateError` on a closed pool, and what the driver raises when it cannot connect.
--- Complexity: time O(k), space O(1)
--- k number of idle connections checked
---@async
---@return hecate.sql.Connection
function Pool:acquire()
  if self._closed then error(core.StateError("sql.Pool: the pool is closed"), 2) end
  local ok, permit = pcall(reactor.deadline, self._acquire_timeout, self._slots.acquire, self._slots)
  if not ok then
    if core.is_instance_of(permit, core.DeadlineExceededError) then
      error(errors.PoolTimeoutError({
        message = ("sql.Pool: no connection available within %s seconds"):format(self._acquire_timeout),
        context = { max_size = self._max_size },
      }), 2)
    end
    error(permit, 0)
  end
  local ready, connection, created = pcall(function()
    if self._closed then error(core.StateError("sql.Pool: the pool is closed"), 0) end
    while #self._idle > 0 do
      local entry = table.remove(self._idle)
      if self:_usable(entry) then return entry.connection, entry.created end
      self:_discard(entry.connection)
      -- a check may have swallowed a cancellation: raise it here, before the next idle connection is lost to it
      reactor.sleep(0)
    end
    local opened = self._connect()
    self._stats.opened = self._stats.opened + 1
    return opened, reactor.now()
  end)
  if not ready then
    permit:release()
    error(connection, 0)
  end
  self._lent[connection] = { permit = permit, created = created }
  return connection
end

--- Gives a connection back. It returns to the idle list after `reset()` (when the connection has one); it is closed
--- instead when the pool is closed, its lifetime is over, or the reset fails.
---
--- Raises `hecate.core.ArgumentError` for a connection this pool did not lend.
--- Complexity: time O(1), space O(1)
---@async
---@param connection hecate.sql.Connection
---@param broken? boolean  true when the connection must not be reused
function Pool:release(connection, broken)
  local lease = self._lent[connection]
  if lease == nil then
    error(core.ArgumentError("sql.Pool: release of a connection this pool did not lend"), 2)
  end
  self._lent[connection] = nil
  local keep = not broken and not self._closed
  if keep and self._max_lifetime and reactor.now() - lease.created >= self._max_lifetime then keep = false end
  if keep and connection.reset then
    -- The reset must finish even if the caller is being cancelled; it is bounded.
    local ok = pcall(reactor.shield, 5, connection.reset, connection)
    keep = ok
  end
  if keep then
    self._idle[#self._idle + 1] = { connection = connection, created = lease.created, idle_since = reactor.now() }
  else
    self:_discard(connection)
  end
  lease.permit:release()
end

--- Lends a connection for the duration of `fn(connection)`, gives it back afterwards and returns the results of
--- `fn`. A failure of `fn` is raised again unchanged. The connection is discarded, not reused, when `fn` failed with
--- something other than a database error (a cancellation or a deadline may leave a statement half-sent), or with a
--- `ConnectionError`.
--- Complexity: time O(k), space O(1)
--- k number of idle connections checked
---@async
---@param fn fun(connection: hecate.sql.Connection): any
---@return any ...
function Pool:with(fn)
  local connection = self:acquire()
  local packed = table.pack(pcall(fn, connection))
  local failure = packed[2]
  local broken = false
  if not packed[1] then
    broken = not core.is_instance_of(failure, errors.DatabaseError)
      or core.is_instance_of(failure, errors.ConnectionError)
  end
  self:release(connection, broken)
  if not packed[1] then error(failure, 0) end
  return table.unpack(packed, 2, packed.n)
end

--- Closes the idle connections and refuses later `acquire`s; connections still lent are closed when given back.
--- Complexity: time O(k), space O(1)
--- k number of idle connections
---@async
function Pool:close()
  self._closed = true
  local idle = self._idle
  self._idle = {}
  for _, entry in ipairs(idle) do close_quietly(entry.connection) end
end

--- Counters of the pool.
--- Complexity: time O(k), space O(1)
--- k number of connections lent
---@return { idle: integer, lent: integer, waiting: integer, opened: integer, discarded: integer }
function Pool:stats()
  local lent = 0
  for _ in pairs(self._lent) do lent = lent + 1 end
  return { idle = #self._idle, lent = lent, waiting = self._slots:waiting(),
    opened = self._stats.opened, discarded = self._stats.discarded }
end

return core.finalise(Pool)
