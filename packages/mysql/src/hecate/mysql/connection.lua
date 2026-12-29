-- A session: the `hecate.sql` connection over the native module (`native/README.md`, ADR 0037). The module runs the
-- protocol on its own thread; each operation is started, its end announced by one byte on the completion stream, its
-- result taken. One operation at a time (the lock of the connection). A call that is cancelled or whose deadline expires
-- stops the statement on the server and closes the connection.
global <const> require, type, error, pcall, next, table

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local codecs = require("hecate.mysql.codecs")
local errors = require("hecate.mysql.errors")

local ArgumentError = core.ArgumentError
local transactions = require("hecate.sql.transaction")

-- Seconds allowed to the server to stop the statement of a call that was cancelled.
local CANCEL_TIMEOUT = 5

local ISOLATION = {
  ["read uncommitted"] = "READ UNCOMMITTED", ["read committed"] = "READ COMMITTED",
  ["repeatable read"] = "REPEATABLE READ", serializable = "SERIALIZABLE",
}

--- A session. Concurrent computations may share one: each call holds it until its result is taken.
---@class hecate.mysql.Connection
---@field private _handle table  the handle of the native module
---@field private _lock hecate.reactor.Mutex
---@field private _closed boolean
---@field Statement hecate.mysql.Statement
---@overload fun(handle: table, completion: hecate.net.Stream, info: table, options: table): hecate.mysql.Connection
local Connection = core.class("Connection", nil, { implements = { sql.Connection } })

--- Wraps a connected handle of the native module and its wake-up stream. Prefer `mysql.connect`.
---@param handle table
---@param completion hecate.net.Stream
---@param info { server_version: string, connection_id: integer, secure: boolean }
---@param options table
---@private
function Connection:init(handle, completion, info, options)
  self._handle, self._done = handle, completion
  self._version, self._id, self._secure = info.server_version, info.connection_id, info.secure == true
  self._database = options.database
  self._lock = reactor.Mutex()
  self._closed, self._pending = false, false
end

--- The version of the server as it reports it (`8.4.3`, `10.11.6-MariaDB`).
---@return string
function Connection:server_version() return self._version end

---@return boolean
function Connection:is_mariadb() return self._version:find("MariaDB", 1, true) ~= nil end

--- The identifier the server gave the session (`CONNECTION_ID()`).
---@return integer
function Connection:connection_id() return self._id end

--- Whether the connection is encrypted with TLS.
---@return boolean
function Connection:is_secure() return self._secure end

---@return boolean
function Connection:is_closed() return self._closed end

--- Closes the connection (idempotent, never suspends). The server rolls back a transaction left open.
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._handle:close()
  self._done:close()
end

--- Closes the connection when a `<close>` variable goes out of scope.
function Connection:__close() self:close() end

-- A connection dropped without `close` would keep its wake-up stream: libuv holds it until it is closed.
function Connection:__gc() pcall(self.close, self) end

---@private
function Connection:_check_open()
  if self._closed then error(core.StateError("mysql: the connection is closed"), 0) end
end

--- Starts `name` on the handle and waits for its result.
---@async
---@param name string
---@param ... any
---@return any value
---@private
function Connection:_call(name, ...)
  self:_check_open()
  local handle = self._handle
  handle[name](handle, ...)
  self._pending = true
  if self._done:read(1) == nil then
    error(sql.ConnectionError({ message = "mysql: the connection was lost", context = { reason = "closed" } }), 0)
  end
  self._pending = false
  local value, failure = handle:take()
  if value == nil then
    if errors.fatal(failure) then self:close() end
    error(errors.of(failure), 0)
  end
  return value
end

local function interrupted(failure)
  return core.is_instance_of(failure, core.CancellationError) or core.is_instance_of(failure, core.DeadlineExceededError)
end

--- Closes the connection after a call stopped part way. When the caller was cancelled or its deadline expired, the
--- server is first asked to stop the statement, which would otherwise run to its end, and its answer is awaited (under
--- a shield, at most five seconds) so that the request is not dropped with the session.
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

--- Runs `body` holding the connection. A database or argument error leaves the session usable (the module stays in
--- step with the server); anything else closes it.
---@async
---@param body fun(): any
---@return any
---@private
function Connection:_guarded(body)
  self:_check_open()
  local permit <close> = self._lock:lock()
  self:_check_open()
  local ok, result = pcall(body)
  if not ok then
    if not (core.is_instance_of(result, sql.DatabaseError) or core.is_instance_of(result, ArgumentError)) then
      self:_interrupt(result)
    end
    error(result, 0)
  end
  return result
end

---@param value { columns: hecate.sql.Column[], tuples: table[], affected: integer, last_insert_id?: integer }
---@return hecate.sql.ResultSet
local function result_set(value)
  return sql.ResultSet({ columns = value.columns, tuples = value.tuples, affected = value.affected,
    last_insert_id = value.last_insert_id })
end

--- The values the module receives, in the order of the server's placeholders.
---@param order (integer|string)[]
---@param parameters table
---@return any[] values
---@return integer count
local function bound(order, parameters)
  if #parameters > 0 and #parameters ~= #order then
    error(ArgumentError(("mysql: the statement takes %d parameter(s), %d given"):format(#order, #parameters)), 0)
  end
  local values, encoded = sql.bind(order, parameters), {}
  for i = 1, #order do encoded[i] = codecs.encode(values[i]) end
  return encoded, #order
end

--- Runs one statement and returns its result set (*suspends*). The statement is prepared on first use and cached in the
--- session; the parameters are bound, never interpolated. The placeholders are `?` (positional list) or `:name` (a table
--- of names); `sql.NULL` binds NULL. An expression tree of `hecate.query` is translated first (`hecate.sql.dialect`).
---
--- Raises the `hecate.sql` error of the server's error, `hecate.core.ArgumentError` for a wrong count or a value that
--- cannot be bound, and closes the connection on a failure of the transport or a cancellation.
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:query(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "query") end
  if type(text) ~= "string" then error(ArgumentError("mysql: the statement must be a string"), 2) end
  local values, count = {}, 0
  if parameters ~= nil and next(parameters) ~= nil then
    local translated, order = sql.translate_placeholders(text, "question")
    values, count = bound(order, parameters)
    text = translated
  end
  return self:_guarded(function() return result_set(self:_call("query", text, values, count)) end)
end

--- As `query`; the name says the statement is run for its effect (`affected()` of the result).
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:execute(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "execute") end
  return self:query(text, parameters)
end

--- A prepared statement of the session, reusable until closed. It holds its text only: what is prepared lives in the
--- bounded statement cache of the session, so a statement that is never closed costs nothing.
---@class hecate.mysql.Statement
---@overload fun(connection: hecate.mysql.Connection, text: string, order: (integer|string)[]): hecate.mysql.Statement
local Statement = core.class("Statement", nil, { implements = { sql.Statement } })

---@param connection hecate.mysql.Connection
---@param text string  with `?` placeholders
---@param order (integer|string)[]
function Statement:init(connection, text, order)
  self._connection, self._text, self._order, self._closed = connection, text, order, false
end

--- Executes the statement with `parameters` (*suspends*).
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:execute(parameters)
  if self._closed then error(core.StateError("mysql: the statement is closed"), 2) end
  local values, count = bound(self._order, parameters or {})
  local connection = self._connection
  ---@diagnostic disable-next-line: invisible  -- friend class
  return connection:_guarded(function() return result_set(connection:_call("query", self._text, values, count)) end)
end

--- As `execute`.
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:query(parameters) return self:execute(parameters) end

--- Closes the statement: it cannot be executed afterwards.
function Statement:close() self._closed = true end

function Statement:__close() self:close() end

Connection.Statement = core.finalise(Statement)

--- Prepares `text` now (*suspends*), so that a syntax error is raised here, and returns the statement.
---@async
---@param text string
---@return hecate.mysql.Statement
function Connection:prepare(text)
  if type(text) ~= "string" then error(ArgumentError("mysql: the statement must be a string"), 2) end
  local translated, order = sql.translate_placeholders(text, "question")
  self:_guarded(function() return self:_call("prepare", translated) end)
  return Statement(self, translated, order)
end

--- Runs `fn(tx)` in a transaction (`hecate.sql.transaction`): a savepoint when nested. MySQL has no
--- `BEGIN ISOLATION LEVEL`: the isolation level and the access mode of an outermost transaction are set with
--- `SET TRANSACTION` just before it.
---@async
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function Connection:transaction(fn, options)
  if options and transactions.depth(self) == 0 and (options.isolation or options.read_only) then
    local modes = {}
    if options.isolation then
      local level = ISOLATION[options.isolation]
      if not level then error(ArgumentError("mysql: unknown isolation level " .. options.isolation), 2) end
      modes[1] = "ISOLATION LEVEL " .. level
    end
    if options.read_only then modes[#modes + 1] = "READ ONLY" end
    self:execute("SET TRANSACTION " .. table.concat(modes, ", "))
    options = {}
  end
  return transactions.transaction(self, fn, options)
end

--- The descriptor of the session: the dialect (`mysql` or `mariadb`), the server's version and the capabilities;
--- `RETURNING` is one of MariaDB 10.5 and later.
---@return { dialect: string, version: string, capabilities: table }
function Connection:descriptor()
  local mariadb = self:is_mariadb()
  local major, minor = self._version:match("^(%d+)%.(%d+)")
  local returning = mariadb and major ~= nil and (major + 0 > 10 or (major + 0 == 10 and minor + 0 >= 5))
  return { dialect = mariadb and "mariadb" or "mysql", version = self._version,
    capabilities = { returning = returning, prepared_statements = true, savepoints = true } }
end

--- Whether the server answers (*suspends*). Never raises.
---@async
---@return boolean
function Connection:ping()
  if self._closed then return false end
  return (pcall(self._guarded, self, function() return self:_call("batch", "DO 1") end))
end

-- The library cannot send `COM_RESET_CONNECTION`: the session is restored with statements, sent together.
local RESET = "ROLLBACK; UNLOCK TABLES; DO RELEASE_ALL_LOCKS(); "
  .. "SET autocommit = 1, sql_mode = @@GLOBAL.sql_mode, time_zone = '+00:00', NAMES utf8mb4"

--- Restores the session for the next user (the pool calls it when the connection comes back): rolls back a transaction
--- left open, releases locks, restores `autocommit`, the SQL mode, the time zone, the character set and the database.
--- User variables and temporary tables remain (README, "Limitations").
---@async
function Connection:reset()
  local statements = RESET
  if self._database then statements = statements .. "; USE `" .. self._database:gsub("`", "``") .. "`" end
  self:_guarded(function() return self:_call("batch", statements) end)
end

return core.finalise(Connection)
