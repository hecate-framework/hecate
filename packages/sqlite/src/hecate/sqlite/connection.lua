-- A connection: the `hecate.sql` connection over the native module (`native/README.md`, ADR 0037, OQ-182). The module
-- keeps the SQLite connection on a worker thread of its own; each operation is started, its end announced by one byte on
-- the completion stream, its result taken. One operation at a time (the lock of the connection). A call that is cancelled
-- or whose deadline expires interrupts the statement (https://sqlite.org/c3ref/interrupt.html) and closes the connection.
global <const> require, type, error, pcall, next, math

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local codecs = require("hecate.sqlite.codecs")
local errors = require("hecate.sqlite.errors")

local ArgumentError = core.ArgumentError

-- Seconds allowed to the worker to stop an interrupted statement.
local CANCEL_TIMEOUT = 5

--- A connection. Concurrent computations may share one: each call holds it until its result is taken.
---@class hecate.sqlite.Connection : hecate.sql.Connection
---@field private _handle table  the handle of the native module
---@field private _lock hecate.reactor.Mutex
---@field private _closed boolean
---@field Statement hecate.sqlite.Statement
---@overload fun(handle: table, completion: hecate.net.Stream, info: { version: string }, instrumentation?: hecate.sql.Instrumentation): hecate.sqlite.Connection
local Connection = core.class("Connection", nil, { implements = { sql.Connection } })

--- Wraps a connected handle of the native module and its wake-up stream. Prefer `sqlite.connect`.
---@param handle table
---@param completion hecate.net.Stream
---@param info { version: string }
---@param instrumentation? hecate.sql.Instrumentation
---@private
function Connection:init(handle, completion, info, instrumentation)
  self._instrumentation = instrumentation
  self._handle, self._done, self._version = handle, completion, info.version
  self._lock = reactor.Mutex()
  self._closed, self._pending = false, false
  self._translations, self._translated = {}, 0
end

--- The version of the SQLite library (`3.51.0`).
--- Complexity: time O(1), space O(1)
---@return string
function Connection:server_version() return self._version end

--- Complexity: time O(1), space O(1)
---@return boolean
function Connection:is_closed() return self._closed end

--- Closes the connection (idempotent, never suspends). The worker interrupts the statement it runs, if any, and closes the
--- database; SQLite rolls back a transaction left open.
--- Complexity: time O(1), space O(1)
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._handle:close()
  self._done:close()
end

--- Closes the connection when a `<close>` variable goes out of scope.
--- Complexity: time O(1), space O(1)
function Connection:__close() self:close() end

-- A connection dropped without `close` would keep its wake-up stream: libuv holds it until it is closed.
function Connection:__gc() pcall(self.close, self) end

---@private
function Connection:_check_open()
  if self._closed then error(core.StateError("sqlite: the connection is closed"), 0) end
end

local function interrupted(failure)
  return core.is_instance_of(failure, core.CancellationError) or core.is_instance_of(failure, core.DeadlineExceededError)
end

--- Takes the result of the operation that has ended.
---@return any value
---@private
function Connection:_take()
  local handle = self._handle
  local value, failure = handle:take()
  if value == nil then
    if errors.fatal(failure) then self:close() end
    error(errors.of(failure), 0)
  end
  return value
end

--- Waits for the end of the operation the worker runs: one byte on the completion stream, then its result.
---@async
---@return any value
---@private
function Connection:_await()
  self._pending = true
  local ok, byte = pcall(self._done.read, self._done, 1)
  if not ok then
    -- `close` called while this call waited: the stream was closed under it
    if self._closed and not interrupted(byte) then
      error(sql.ConnectionError({ message = "sqlite: the connection was closed during the call", context = { reason = "closed" } }), 0)
    end
    error(byte, 0)
  end
  if byte == nil then
    error(sql.ConnectionError({ message = "sqlite: the connection was lost", context = { reason = "closed" } }), 0)
  end
  self._pending = false
  return self:_take()
end

--- Starts `name` on the handle and waits for its result. A short read may run on the calling thread (`native/README.md`):
--- the handle then says so, its result is there, and nothing suspends.
---@async
---@param name string
---@param ... any
---@return any value
---@private
function Connection:_call(name, ...)
  self:_check_open()
  local handle = self._handle
  if handle[name](handle, ...) then return self:_take() end
  return self:_await()
end

--- Closes the connection after a call stopped part way. When the caller was cancelled or its deadline expired, the
--- statement is first interrupted, which would otherwise run to its end, and the answer of the worker is awaited (under a
--- shield, at most five seconds) so that the request is not dropped with the connection. A transaction the statement
--- belonged to is rolled back by SQLite.
---@async
---@param failure any
---@private
function Connection:_interrupt(failure)
  if self._closed then return end
  if interrupted(failure) and self._pending and self._handle:cancel() then
    pcall(reactor.shield, CANCEL_TIMEOUT, self._done.read, self._done, 1)
  end
  self:close()
end

--- Runs `body` holding the connection. A database or argument error leaves the connection usable; anything else
--- closes it.
---@async
---@param body fun(): any
---@return any
---@private
function Connection:_guarded(body)
  self:_check_open()
  local permit <close> = self._lock:lock()
  self:_check_open()
  local ok, result = pcall(body)
  if not ok then self:_failed(result) end
  return result
end

--- Raises `failure`, after closing the connection unless it is a database or argument error, which leave it usable.
---@async
---@param failure any
---@private
function Connection:_failed(failure)
  if not (core.is_instance_of(failure, sql.DatabaseError) or core.is_instance_of(failure, ArgumentError)) then
    self:_interrupt(failure)
  end
  error(failure, 0)
end

---@param value { columns: hecate.sql.Column[], tuples: table[], affected: integer, last_insert_id?: integer }
---@return hecate.sql.ResultSet
local function result_set(value)
  return sql.ResultSet({ columns = value.columns, tuples = value.tuples, affected = value.affected,
    last_insert_id = value.last_insert_id })
end

--- The values the module receives, in the order of the placeholders. The module refuses a value it cannot bind
--- (`ArgumentError`).
---@param order (integer|string)[]
---@param parameters table
---@return any[] values
---@return integer count
local function bound(order, parameters)
  local values, count = parameters, #parameters
  if #order > 0 then
    -- the parameters are a list for `?` and a table for `:name`
    values, count = sql.bind(order, parameters), #order
  end
  local encoded = {}
  for index = 1, count do encoded[index] = codecs.encode(values[index]) end
  return encoded, count
end

--- Runs a statement on a connection that nobody holds: a short read runs at once, on this thread, and cannot be
--- interleaved with another call.
---@async
---@param text string  with `?` placeholders
---@param values any[]
---@param count integer
---@return hecate.sql.ResultSet
---@private
function Connection:_run_free(text, values, count)
  local handle = self._handle
  if handle:query(text, values, count) then return result_set(self:_take()) end
  -- It went to the worker: this call holds the connection (free, since nothing suspended) until its result is taken.
  local permit <close> = self._lock:try_lock()
  local ok, result = pcall(self._await, self)
  if not ok then self:_failed(result) end
  return result_set(result)
end

---@async
---@param text string  with `?` placeholders
---@param values any[]
---@param count integer
---@return hecate.sql.ResultSet
---@private
function Connection:_run(text, values, count)
  if self._closed then error(core.StateError("sqlite: the connection is closed"), 0) end
  local instrumentation = self._instrumentation
  if not self._lock:is_locked() then
    if not instrumentation then return self:_run_free(text, values, count) end
    -- `measure` does not suspend before it calls: the connection is still free
    return instrumentation:measure(text, self._run_free, self, text, values, count)
  end
  local function run() return result_set(self:_call("query", text, values, count)) end
  if not instrumentation then return self:_guarded(run) end
  -- inside the lock: the wait for the connection is not counted
  return self:_guarded(function() return instrumentation:measure(text, run) end)
end

local NO_VALUES = {}

--- The most statement texts whose translation a connection remembers.
local MAX_TRANSLATIONS = 256

--- The text of a statement with its placeholders translated, and the order of the parameters; remembered per text.
---@param text string
---@return string translated
---@return (integer|string)[] order
---@private
function Connection:_translate(text)
  local entry = self._translations[text]
  if not entry then
    local translated, order = sql.translate_placeholders(text, "question")
    entry = { translated, order }
    if self._translated >= MAX_TRANSLATIONS then self._translations, self._translated = {}, 0 end
    self._translations[text] = entry
    self._translated = self._translated + 1
  end
  return entry[1], entry[2]
end

--- Runs one statement and returns its result set (*suspends*). The statement is prepared on first use and kept in the
--- bounded statement cache of the connection; the parameters are bound, never interpolated. The placeholders are `?`
--- (a list) or `:name` (a table of names); `sql.NULL` binds NULL. An expression tree of `hecate.query` is translated first
--- (`hecate.sql.dialect`).
---
--- Raises the `hecate.sql` error of the failure of SQLite, `hecate.core.ArgumentError` for a wrong number of parameters or a
--- value that cannot be bound, and closes the connection when the call is cancelled.
--- Complexity: time O(n), space O(n + m)
--- n length of the statement and number of parameters
--- m number of values of the result
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:query(text, parameters)
  if type(text) ~= "string" then
    if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "query") end
    error(ArgumentError("sqlite: the statement must be a string"), 2)
  end
  -- without parameters the text is sent as written: SQLite says whether it expects some
  if parameters == nil or next(parameters) == nil then return self:_run(text, NO_VALUES, 0) end
  local translated, order = self:_translate(text)
  local values, count = bound(order, parameters)
  return self:_run(translated, values, count)
end

--- As `query`; the name says the statement is run for its effect (`affected()` of the result).
--- Complexity: time O(n), space O(n + m)
--- n length of the statement and number of parameters
--- m number of values of the result
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:execute(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "execute") end
  return self:query(text, parameters)
end

--- A prepared statement of the connection, reusable until closed. It holds its text only: what is prepared lives in the
--- bounded statement cache of the connection, so a statement that is never closed costs nothing.
---@class hecate.sqlite.Statement : hecate.sql.Statement
---@overload fun(connection: hecate.sqlite.Connection, text: string, order: (integer|string)[]): hecate.sqlite.Statement
local Statement = core.class("Statement", nil, { implements = { sql.Statement } })

--- Creates a statement of `connection`; prefer `Connection:prepare`.
--- Complexity: time O(1), space O(1)
---@param connection hecate.sqlite.Connection
---@param text string  with `?` placeholders
---@param order (integer|string)[]
function Statement:init(connection, text, order)
  self._connection, self._text, self._order, self._closed = connection, text, order, false
end

--- Executes the statement with `parameters` (*suspends*): a list for `?`, a table for `:name`.
--- Complexity: time O(n), space O(n + m)
--- n number of parameters
--- m number of values of the result
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:execute(parameters)
  if self._closed then error(core.StateError("sqlite: the statement is closed"), 2) end
  local values, count = bound(self._order, parameters or {})
  ---@diagnostic disable-next-line: invisible  -- friend class
  return self._connection:_run(self._text, values, count)
end

--- As `execute`.
--- Complexity: time O(n), space O(n + m)
--- n number of parameters
--- m number of values of the result
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:query(parameters) return self:execute(parameters) end

--- Closes the statement: it cannot be executed afterwards.
--- Complexity: time O(1), space O(1)
function Statement:close() self._closed = true end

--- Closes the statement when a `<close>` variable goes out of scope.
--- Complexity: time O(1), space O(1)
function Statement:__close() self:close() end

Connection.Statement = core.finalise(Statement)

--- Prepares `text` now (*suspends*), so that a syntax error is raised here, and returns the statement.
--- Complexity: time O(n), space O(n)
--- n length of the statement
---@async
---@param text string
---@return hecate.sqlite.Statement
function Connection:prepare(text)
  if type(text) ~= "string" then error(ArgumentError("sqlite: the statement must be a string"), 2) end
  local translated, order = self:_translate(text)
  self:_guarded(function() return self:_call("prepare", translated) end)
  return Statement(self, translated, order)
end

--- Runs `fn(tx)` in a transaction (a savepoint when nested). SQLite is always serializable: `isolation = "serializable"`
--- is accepted, any other level raises `ArgumentError`, and so does `read_only` (open the database read-only instead).
--- Complexity: time O(1), space O(1)
---@async
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function Connection:transaction(fn, options)
  options = options or {}
  if options.isolation ~= nil and options.isolation ~= "serializable" then
    error(ArgumentError("sqlite.transaction: SQLite is serializable; no other isolation level is available"), 2)
  end
  if options.read_only then
    error(ArgumentError("sqlite.transaction: read_only is not available; open the database with readonly = true"), 2)
  end
  return sql.transaction(self, fn, {})
end

--- Complexity: time O(1), space O(1)
---@return { dialect: string, version: string, capabilities: table }
function Connection:descriptor()
  return { dialect = "sqlite", version = self._version, capabilities = { savepoints = true } }
end

--- Restores the connection for the next user (the pool calls it when the connection comes back): a transaction left open
--- is rolled back. What a statement changed outside a transaction (`PRAGMA`, temporary tables, attached databases) stays.
--- Complexity: time O(1), space O(1)
---@async
function Connection:reset()
  self:_check_open()
  self:_guarded(function() return self:_call("reset") end)
end

--- Whether the connection answers (*suspends*). Never raises.
--- Complexity: time O(1), space O(1)
---@async
---@return boolean
function Connection:ping()
  if self._closed then return false end
  return (pcall(self._guarded, self, function() return self:_call("query", "SELECT 1", {}, 0) end))
end

return core.finalise(Connection)
