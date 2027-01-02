-- A session: the `hecate.sql` connection over the native module (`native/README.md`, ADR 0037). The module runs the
-- protocol on its own thread; each operation is started, its end announced by one byte on the completion stream, its
-- result taken. One operation at a time (the lock of the connection). A call that is cancelled or whose deadline expires
-- cancels the statement on the server and closes the connection.
global <const> require, type, error, pcall, ipairs, table, next, coroutine, utf8

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local log = require("hecate.log")
local codecs = require("hecate.postgresql.codecs")
local errors = require("hecate.postgresql.errors")
local events = require("hecate.postgresql.events")

local Notification, Notice = events.Notification, events.Notice
local ArgumentError = core.ArgumentError
local transactions = sql.transaction

-- Seconds allowed to the server to cancel the statement of a call that was cancelled.
local CANCEL_TIMEOUT = 5
-- Bytes of `copy_from` chunks gathered before they are handed to the module.
local COPY_BUFFER = 64 * 1024
-- How many dropped notifications pass between two warnings, so that a flood of notifications is not a flood of log.
local DROP_REPORT_EVERY = 1000

--- A session. Concurrent computations may share one: each call holds it until its result is taken.
---@class hecate.postgresql.Connection
---@field private _handle table  the handle of the native module
---@field private _lock hecate.reactor.Mutex
---@field private _closed boolean
---@field Statement hecate.postgresql.Statement
---@field Pipeline hecate.postgresql.Pipeline
---@overload fun(handle: table, completion: hecate.net.Stream, wake: hecate.net.Stream, info: table, options: table): hecate.postgresql.Connection
local Connection = core.class("Connection", nil, { implements = { sql.Connection } })

--- Wraps a connected handle of the native module and its two wake-up streams. Prefer `postgresql.connect`.
---@param handle table
---@param completion hecate.net.Stream
---@param wake hecate.net.Stream
---@param info { server_version?: string, backend_pid?: integer, secure?: boolean }
---@param options table
---@private
function Connection:init(handle, completion, wake, info, options)
  self._handle, self._done, self._wake = handle, completion, wake
  self._version, self._pid, self._secure = info.server_version, info.backend_pid, info.secure == true
  self._lock = reactor.Mutex()
  self._closed, self._lost, self._pending, self._quiet, self._signalled = false, false, false, false, false
  self._on_notice, self._on_notification = options.on_notice, options.on_notification
  self._limit = options.max_queued_notifications or 1024
  self._logger, self._instrumentation = options.logger, options.instrumentation or nil
  self._notifications, self._dropped = {}, 0
end

-- State ------------------------------------------------------------------------------------------------------------

--- The version of the server as it reports it (`16.2`, `15.5 (Debian 15.5-1.pgdg120+1)`).
--- Complexity: time O(1), space O(1)
---@return string|nil
function Connection:server_version() return self._version end

--- The process identifier of the backend serving this session.
--- Complexity: time O(1), space O(1)
---@return integer|nil
function Connection:backend_pid() return self._pid end

--- Whether the connection is encrypted with TLS.
--- Complexity: time O(1), space O(1)
---@return boolean
function Connection:is_secure() return self._secure end

--- Complexity: time O(1), space O(1)
---@return boolean
function Connection:is_closed() return self._closed end

--- Closes the connection (idempotent, never suspends). The server rolls back a transaction left open.
--- Complexity: time O(1), space O(1)
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._handle:close()
  self._done:close()
  self._wake:close()
end

--- As `close` (the native module says goodbye to the server when it drops the session).
--- Complexity: time O(1), space O(1)
function Connection:terminate() self:close() end

--- Closes the connection when a `<close>` variable goes out of scope.
--- Complexity: time O(1), space O(1)
function Connection:__close() self:close() end

-- A connection dropped without `close` would keep its two wake-up streams: libuv holds them until they are closed.
function Connection:__gc() pcall(self.close, self) end

---@private
function Connection:_check_open()
  if self._closed then error(core.StateError("postgresql: the connection is closed"), 0) end
end

-- The connection is held while `on_notice`, `on_notification` and the source or sink of a `COPY` run: a call that waits
-- for it would never return.
---@private
function Connection:_check_callback()
  if self._callback and self._callback == coroutine.running() then
    error(core.StateError("postgresql: a callback (on_notice, on_notification, a COPY source or sink) cannot use its own connection"), 0)
  end
end

--- Calls `fn`, a function of the application that runs while the connection is held, marked so that it cannot use it.
---@param fn function
---@return boolean ok
---@return any result
---@private
function Connection:_in_callback(fn, ...)
  local previous = self._callback
  self._callback = coroutine.running()
  local ok, result = pcall(fn, ...)
  self._callback = previous
  return ok, result
end

-- Events -----------------------------------------------------------------------------------------------------------

---@param notification hecate.postgresql.Notification
---@private
function Connection:_enqueue(notification)
  local queue = self._notifications
  if #queue >= self._limit then
    table.remove(queue, 1)
    self._dropped = self._dropped + 1
    if self._dropped % DROP_REPORT_EVERY == 1 then
      -- neither the channel nor the payload is logged (OQ-111); logging never raises
      local logger = self._logger or log.default()
      pcall(logger.log, logger, "warning", "postgresql.notification_dropped",
        { dropped = self._dropped, limit = self._limit })
    end
  end
  queue[#queue + 1] = notification
end

--- Handles what the server said on its own since the last drain. Raises what a callback raised, after all the events
--- were handled. The module writes one byte each time its queue of events stops being empty: it is read here, unless
--- `next_notification` already read it (`_signalled`), so that unread bytes never pile up.
---@async
---@param queue_all? boolean  queue notifications even when there is an `on_notification` (`next_notification`)
---@private
function Connection:_drain_events(queue_all)
  local failure
  local function call(fn, value)
    local ok, err = self:_in_callback(fn, value)
    if not ok and failure == nil then failure = err end
  end
  local list = self._handle:events()
  for _, event in ipairs(list) do
    if event.kind == "notification" then
      local notification = Notification(event.pid, event.channel, event.payload)
      if self._on_notification and not queue_all then call(self._on_notification, notification)
      else self:_enqueue(notification) end
    elseif event.kind == "notice" then
      if self._on_notice and not self._quiet then
        call(self._on_notice, Notice({ severity = event.severity, sqlstate = event.sqlstate,
          message = errors.clean(event.message or ""), hint = event.hint and errors.clean(event.hint) or nil }))
      end
    elseif event.kind == "closed" then
      self._lost = true
    end
  end
  -- after the events are kept: a wait cancelled here loses none of them
  if #list > 0 then
    if not self._signalled and not self._closed then self._wake:read(1) end
    self._signalled = false
  end
  if self._lost then self:close() end
  if failure ~= nil then error(failure, 0) end
end

-- Operations -------------------------------------------------------------------------------------------------------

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
    error(sql.ConnectionError({ message = "postgresql: the connection was lost", context = { reason = "closed" } }), 0)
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
--- server is first asked to cancel the statement, which would otherwise run to its end, and its answer is awaited (under
--- a shield, at most five seconds) so that the request is not dropped with the session.
---@async
---@param failure any
---@private
function Connection:_interrupt(failure)
  if self._closed then return end
  if interrupted(failure) and self._handle:cancel() and self._pending then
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
  self:_check_callback()
  self:_check_open()
  local permit <close> = self._lock:lock()
  self:_check_open()
  local ok, result = pcall(body)
  if not ok and not (core.is_instance_of(result, sql.DatabaseError) or core.is_instance_of(result, ArgumentError)) then
    self:_interrupt(result)
    error(result, 0)
  end
  local drained, failure = pcall(self._drain_events, self)
  if not ok then error(result, 0) end
  if not drained then error(failure, 0) end
  return result
end

--- Runs `body` holding the connection, as one statement of the instrumentation: the wait for the connection is not
--- counted.
---@async
---@param statement string
---@param body fun(): any
---@return any
---@private
function Connection:_statement(statement, body)
  local instrumentation = self._instrumentation
  if not instrumentation then return self:_guarded(body) end
  return self:_guarded(function() return instrumentation:measure(statement, body) end)
end

---@param value { columns: hecate.sql.Column[], tuples: table[], affected: integer }
---@return hecate.sql.ResultSet
local function result_set(value)
  return sql.ResultSet({ columns = value.columns, tuples = value.tuples, affected = value.affected })
end

-- Whether `text` must go through the simple query protocol: it holds several statements, or starts with a transaction or
-- session command (which would otherwise fill the statement cache). Literals, quoted names and comments are skipped.
local SIMPLE = { begin = true, start = true, commit = true, ["end"] = true, rollback = true, abort = true,
  savepoint = true, release = true, set = true, reset = true, discard = true, listen = true, unlisten = true }

local function needs_batch(text)
  local i, ended, first = 1, false, true
  while true do
    local at = text:find("%S", i)
    if not at then return false end
    local c, two = text:sub(at, at), text:sub(at, at + 1)
    if two == "--" then
      i = (text:find("\n", at, true) or #text) + 1
    elseif two == "/*" then
      local _, stop = text:find("*/", at + 2, true)
      i = (stop or #text) + 1
    elseif ended then
      return true
    else
      if first then
        first = false
        local word = text:match("^%a+", at)
        if word and SIMPLE[word:lower()] then return true end
      end
      i = at + 1
      if c == ";" then
        ended = true
      elseif c == "'" or c == '"' then
        local escapes = c == "'" and text:sub(at - 1, at - 1):match("^[eE]$") ~= nil
        while i <= #text and text:sub(i, i) ~= c do i = i + ((escapes and text:sub(i, i) == "\\") and 2 or 1) end
        i = i + 1
      elseif c == "$" then
        local tag = text:match("^%$%$", at) or text:match("^%$[%a_][%w_]*%$", at)
        if tag then
          local _, stop = text:find(tag, at + #tag, true)
          i = (stop or #text) + 1
        end
      end
    end
  end
end

--- Translates uniform placeholders; returns the text for the server and the order of the parameters.
---@param text string
---@return string text
---@return (integer|string)[] order
---@return integer highest  the highest native `$n` of a text without uniform placeholders, else 0
local function translate(text)
  local translated, order = sql.translate_placeholders(text, "dollar")
  local highest = 0
  if #order == 0 then
    -- native `$n` text (what the dialect translator of `hecate.sql` produces): the values are bound in order
    for n in text:gmatch("%$(%d+)") do
      local number = n + 0
      if number > highest then highest = number end
    end
  end
  return translated, order, highest
end

-- A text the module cannot send would end the session (an embedded NUL) or raise an error of the binding (bytes that
-- are not UTF-8): both are refused here, without quoting the text (OQ-111).
local function statement_text(text)
  if type(text) ~= "string" then error(ArgumentError("postgresql: the statement must be a string"), 3) end
  if text:find("\0", 1, true) or not utf8.len(text) then
    error(ArgumentError("postgresql: the statement must be UTF-8 without NUL"), 3)
  end
end

local function wrong_count(expected, given)
  return ArgumentError(("postgresql: the statement takes %d parameter(s), %d given"):format(expected, given))
end

--- The values the module receives, in the order of the server's placeholders.
---@param order (integer|string)[]
---@param highest integer
---@param parameters table
---@return any[] values
---@return integer count
local function bound(order, highest, parameters)
  if #order == 0 and highest > 0 then
    order = {}
    for i = 1, highest do order[i] = i end
  end
  if #parameters > 0 and #parameters ~= #order then error(wrong_count(#order, #parameters), 0) end
  return sql.bind(order, parameters), #order
end

local function encode(values, count)
  local encoded = {}
  for i = 1, count do encoded[i] = codecs.encode(values[i]) end
  return encoded
end

--- Sends a statement and returns its result set (*suspends*). The statement is prepared on first use and cached in the
--- session; the parameters are bound, never interpolated, and converted to the type the server inferred. The
--- placeholders are `$n` (positional list) or `:name` (a table of names); `sql.NULL` binds NULL. Without parameters,
--- several statements may be given (the result is the last one's, its values are strings). An expression tree of
--- `hecate.query` is translated first (`hecate.sql.dialect`).
---
--- Raises the `hecate.sql` error of the SQLSTATE the server reported, `hecate.core.ArgumentError` for a wrong count or a
--- value that does not fit, and closes the connection on a failure of the transport or a cancellation.
--- Complexity: time O(n), space O(n + m)
--- n length of the statement and size of the parameters
--- m number of values of the result
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:query(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "query") end
  statement_text(text)
  ---@cast text string
  local values, count = {}, 0
  if parameters ~= nil and next(parameters) ~= nil then
    local translated, order, highest = translate(text)
    values, count = bound(order, highest, parameters)
    values, text = encode(values, count), translated
  else
    if needs_batch(text) then
      -- A `COMMIT` of a transaction that a failed statement aborted succeeds and rolls back: the statement ahead of
      -- it is refused there (`25P02`), so that the caller is not told its work was kept. One round trip.
      local sent = text == "COMMIT" and "SELECT 1; COMMIT" or text
      return self:_statement(text, function() return result_set(self:_call("batch", sent)) end)
    end
  end
  return self:_statement(text, function() return result_set(self:_call("query", text, values, count)) end)
end

--- As `query`; the name says the statement is run for its effect (`affected()` of the result).
--- Complexity: time O(n), space O(n + m)
--- n length of the statement and size of the parameters
--- m number of values of the result
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:execute(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "execute") end
  return self:query(text, parameters)
end

-- Prepared statements ----------------------------------------------------------------------------------------------

--- A prepared statement of the session, reusable until closed. It holds its text only: what is prepared lives in the
--- bounded statement cache of the session, so a statement that is never closed costs nothing.
---@class hecate.postgresql.Statement
---@overload fun(connection: hecate.postgresql.Connection, text: string, order: (integer|string)[], highest: integer): hecate.postgresql.Statement
local Statement = core.class("Statement", nil, { implements = { sql.Statement } })

--- Complexity: time O(1), space O(1)
---@param connection hecate.postgresql.Connection
---@param text string  with `$n` placeholders
---@param order (integer|string)[]
---@param highest integer
function Statement:init(connection, text, order, highest)
  self._connection, self._text, self._order, self._highest, self._closed = connection, text, order, highest, false
end

--- Executes the statement with `parameters` (*suspends*).
--- Complexity: time O(n), space O(n + m)
--- n length of the statement and size of the parameters
--- m number of values of the result
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:execute(parameters)
  if self._closed then error(core.StateError("postgresql: the statement is closed"), 2) end
  local values, count = bound(self._order, self._highest, parameters or {})
  values = encode(values, count)
  local connection = self._connection
  ---@diagnostic disable-next-line: invisible  -- friend class
  return connection:_statement(self._text, function() return result_set(connection:_call("query", self._text, values, count)) end)
end

--- As `execute`.
--- Complexity: time O(n), space O(n + m)
--- n length of the statement and size of the parameters
--- m number of values of the result
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:query(parameters) return self:execute(parameters) end

--- Closes the statement: it cannot be executed afterwards.
--- Complexity: time O(1), space O(1)
function Statement:close() self._closed = true end

--- Complexity: time O(1), space O(1)
function Statement:__close() self:close() end

core.finalise(Statement)

--- Prepares `text` now (*suspends*), so that a syntax error is raised here, and returns the statement.
--- Complexity: time O(n), space O(n)
--- n length of the statement
---@async
---@param text string
---@return hecate.postgresql.Statement
function Connection:prepare(text)
  statement_text(text)
  local translated, order, highest = translate(text)
  self:_guarded(function() return self:_call("prepare", translated) end)
  return Statement(self, translated, order, highest)
end

--- Runs `fn(tx)` in a transaction: `BEGIN`, then `COMMIT`, or `ROLLBACK` when `fn` raises; a nested call is a savepoint
--- (`hecate.sql.transaction`).
--- Complexity: time O(1), space O(1)
---@async
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function Connection:transaction(fn, options) return transactions(self, fn, options) end

--- The descriptor of the session: `{ dialect = "postgresql", version, capabilities }`. `version` is the server's
--- `server_version`.
--- Complexity: time O(1), space O(1)
---@return { dialect: string, version: string|nil, capabilities: table }
function Connection:descriptor()
  return { dialect = "postgresql", version = self._version,
    capabilities = { returning = true, prepared_statements = true, savepoints = true, copy = true, listen_notify = true } }
end

--- Whether the server answers (*suspends*): an empty query. Never raises.
--- Complexity: time O(1), space O(1)
---@async
---@return boolean
function Connection:ping()
  if self._closed then return false end
  return (pcall(self._guarded, self, function() return self:_call("batch", "") end))
end

-- What `DISCARD ALL` does (PostgreSQL documentation, "DISCARD"), without `DEALLOCATE ALL`: the library keeps statements of
-- its own to look types up, and dropping them breaks every later custom type of the session.
-- `reset` sends it behind `ROLLBACK` in one batch, so in one round trip (OQ-202): `ROLLBACK` is accepted in an aborted
-- transaction, and ends the implicit transaction of the batch, so the statements that follow run in a fresh one.
local RESET = "RESET ALL; SET SESSION AUTHORIZATION DEFAULT; CLOSE ALL; UNLISTEN *; SELECT pg_advisory_unlock_all();"
  .. " DISCARD PLANS; DISCARD TEMP; DISCARD SEQUENCES"

--- Restores the state of the session for the next user (the pool calls it when the connection comes back): rolls back a
--- transaction left open, closes cursors, listeners, advisory locks, temporary tables and session parameters. Prepared
--- statements are kept.
--- Complexity: time O(q), space O(1)
--- q number of events waiting to be handled
---@async
function Connection:reset()
  self:_check_open()
  -- `ROLLBACK` outside a transaction answers with a warning that nobody asked for
  self._quiet = true
  local ok, failure = pcall(self._guarded, self, function()
    self:_call("batch", "ROLLBACK; " .. RESET)
  end)
  self._quiet = false
  if not ok then error(failure, 0) end
  self._notifications = {}
end

-- COPY -------------------------------------------------------------------------------------------------------------

--- Loads data into a table with `COPY ... FROM STDIN` (*suspends*): `source` is a list of strings or a function that
--- returns the next chunk (a string, any length, rows may be split anywhere) and `nil` at the end. Returns the number of
--- rows the server reports. If the source raises, the load is aborted on the server (nothing is loaded), the session
--- stays usable and the source's error is raised. The format of the chunks is the one of the statement.
--- Complexity: time O(n), space O(n)
--- n bytes of the statement and of the chunks
---@async
---@param statement string  `COPY table (a, b) FROM STDIN` and its options
---@param source string[]|fun(): string|nil
---@return integer rows
function Connection:copy_from(statement, source)
  statement_text(statement)
  local next_chunk = source
  if type(source) == "table" then
    local index = 0
    next_chunk = function() index = index + 1 return source[index] end
  elseif type(source) ~= "function" then
    error(ArgumentError("postgresql: the source of copy_from is a list of strings or a function"), 2)
  end
  local outcome = self:_statement(statement, function()
    self:_call("copy_in_start", statement)
    local buffer, size = {}, 0
    local function flush()
      if size > 0 then
        self:_call("copy_in_send", table.concat(buffer))
        buffer, size = {}, 0
      end
    end
    local failure
    while true do
      local ok, chunk = self:_in_callback(next_chunk --[[@as function]])
      if not ok then
        -- a cancellation is not a failure of the source: the guard abandons the session
        if interrupted(chunk) then error(chunk, 0) end
        failure = chunk
        break
      end
      if chunk == nil then break end
      if type(chunk) ~= "string" then
        failure = ArgumentError("postgresql: a chunk of copy_from must be a string")
        break
      end
      if #chunk > 0 then
        buffer[#buffer + 1] = chunk
        size = size + #chunk
        if size >= COPY_BUFFER then flush() end
      end
    end
    if failure ~= nil then
      self:_call("copy_in_abort")
      return { failure = failure }
    end
    flush()
    return { rows = self:_call("copy_in_finish") }
  end)
  if outcome.failure ~= nil then error(outcome.failure, 0) end
  return outcome.rows
end

-- Whether a `COPY ... TO STDOUT` writes a header line, and whether it is in the binary format. The options follow
-- `STDOUT` (or, in the old syntax, `BINARY` follows `COPY`); the library does not give the server's row count.
---@param statement string
---@return boolean header
---@return boolean binary
local function copy_format(statement)
  local lowered = statement:lower()
  -- a boolean may be quoted (`HEADER 'false'`): unquoted before the other literals are emptied
  local options = (lowered:match(".*%f[%w_]stdout%f[^%w_](.*)$") or ""):gsub("header%s+'(%a+)'", "header %1")
    :gsub("'[^']*'", "''")
  local header = options:match("%f[%w_]header%f[^%w_]%s*([%w_]*)")
  local off = header == "false" or header == "off" or header == "0"
  return header ~= nil and not off, options:find("%f[%w_]binary%f[^%w_]") ~= nil or lowered:find("^%s*copy%s+binary%s") ~= nil
end

--- Reads a table or a query with `COPY ... TO STDOUT` (*suspends*): `sink(chunk)` is called with each chunk the server
--- sends (a chunk is one row in the text and CSV formats). Without a sink the chunks are returned in a list. Returns the
--- number of rows copied (the header line is not one), or `nil` in the binary format, whose chunks are not rows. If the sink raises, the rest of the stream is read and dropped, the session stays usable and the sink's error is raised.
--- Complexity: time O(n), space O(n)
--- n bytes of the statement and of the data copied
---@async
---@param statement string  `COPY table TO STDOUT` or `COPY (SELECT ...) TO STDOUT`
---@param sink? fun(chunk: string)
---@return integer|nil rows
---@return string[]|nil chunks  when no sink was given
function Connection:copy_to(statement, sink)
  statement_text(statement)
  if sink ~= nil and type(sink) ~= "function" then error(ArgumentError("postgresql: the sink of copy_to is a function"), 2) end
  local chunks = not sink and {} or nil
  local outcome = self:_statement(statement, function()
    self:_call("copy_out_start", statement)
    local count, failure = 0, nil
    while true do
      local chunk = self:_call("copy_out_read")
      if chunk == false then return { rows = count, failure = failure } end
      count = count + 1
      if chunks then
        chunks[#chunks + 1] = chunk
      elseif failure == nil then
        local ok, err = self:_in_callback(sink --[[@as function]], chunk)
        if not ok then
          if interrupted(err) then error(err, 0) end
          failure = err
        end
      end
    end
  end)
  if outcome.failure ~= nil then error(outcome.failure, 0) end
  local header, binary = copy_format(statement)
  if binary then return nil, chunks end
  return outcome.rows - (header and 1 or 0), chunks
end

-- LISTEN / NOTIFY --------------------------------------------------------------------------------------------------

--- Quotes a channel name as an identifier (ISO/IEC 9075-2, 5.4).
---@param name any
---@return string
local function identifier(name)
  if type(name) ~= "string" or name == "" or name:find("\0", 1, true) or #name > 63 then
    error(ArgumentError("postgresql: a channel name is a non-empty string of at most 63 bytes without NUL"), 3)
  end
  return '"' .. name:gsub('"', '""') .. '"'
end

--- Subscribes the session to a channel (`LISTEN`, *suspends*). The notifications arrive in `on_notification` or,
--- without it, in the queue read by `next_notification`. Use a connection of its own for listening:
--- `next_notification` holds it while it waits.
--- Complexity: time O(n), space O(n)
--- n length of the channel name
---@async
---@param channel string
function Connection:listen(channel) self:query("LISTEN " .. identifier(channel)) end

--- Ends a subscription (`UNLISTEN`, *suspends*).
--- Complexity: time O(n), space O(n)
--- n length of the channel name
---@async
---@param channel string
function Connection:unlisten(channel) self:query("UNLISTEN " .. identifier(channel)) end

--- Sends a notification (`pg_notify`, *suspends*): the channel and the payload are bound parameters, so the payload is
--- never written into SQL. The payload is at most 7999 bytes (the server's limit).
--- Complexity: time O(n), space O(n)
--- n length of the channel name and the payload
---@async
---@param channel string
---@param payload? string
function Connection:notify(channel, payload)
  if type(channel) ~= "string" then error(ArgumentError("postgresql: a channel name is a string"), 2) end
  self:query("SELECT pg_notify(?, ?)", { channel, payload or "" })
end

--- Waits for the next notification (*suspends*) and returns it, or `nil` when the connection was closed. A queued
--- notification is returned at once. Cancelling the wait (for example with `reactor.deadline`) loses nothing and keeps
--- the connection usable.
---
--- Raises `hecate.sql.ConnectionError` when the server ends the session during the wait.
--- Complexity: time O(q), space O(q)
--- q number of notifications waiting
---@async
---@return hecate.postgresql.Notification|nil
function Connection:next_notification()
  local queue = self._notifications
  if #queue > 0 then return table.remove(queue, 1) end
  if self._closed then return nil end
  self:_check_callback()
  local permit <close> = self._lock:lock()
  -- a `reset` that ran while this waited for the connection started a new queue
  queue = self._notifications
  while true do
    if not self._closed then self:_drain_events(true) end
    if #queue > 0 then return table.remove(queue, 1) end
    if self._lost then break end
    if self._closed then return nil end
    local ok, byte = pcall(self._wake.read, self._wake, 4096)
    if not ok then
      if interrupted(byte) then error(byte, 0) end
      if self._closed then return nil end
      self:close()
      error(byte, 0)
    end
    if byte == nil then
      if self._closed then return nil end
      self:close()
      break
    end
    self._signalled = true
  end
  error(sql.ConnectionError({ message = "postgresql: the connection was lost", context = { reason = "closed" } }), 0)
end

--- Asks the server to cancel the statement the session is running (PostgreSQL documentation, "Canceling Requests in
--- Progress"). Call it from another computation while this one waits; the statement then fails with SQLSTATE `57014` (the
--- session stays usable). The request travels as the session does (encrypted when it is) and is best effort: the server
--- never answers it. Returns whether it could be started.
--- Complexity: time O(1), space O(1)
---@return boolean sent
function Connection:cancel()
  if self._closed then return false end
  return self._handle:cancel() == true
end

-- Pipelining -------------------------------------------------------------------------------------------------------

--- The statements queued by the function of `pipeline`.
---@class hecate.postgresql.Pipeline
---@overload fun(): hecate.postgresql.Pipeline
local Pipeline = core.class("Pipeline")

--- Creates an empty pipeline (made by `Connection:pipeline`).
--- Complexity: time O(1), space O(1)
function Pipeline:init() self._items = {} end

--- Queues a statement with its parameters (as `Connection:query`).
--- Complexity: time O(n), space O(n)
--- n length of the statement and size of the parameters
---@param text string
---@param parameters? any[]|table<string, any>
---@return hecate.postgresql.Pipeline self
function Pipeline:query(text, parameters)
  statement_text(text)
  local values, count = {}, 0
  if parameters ~= nil and next(parameters) ~= nil then
    local translated, order, highest = translate(text)
    values, count = bound(order, highest, parameters)
    text = translated
  end
  self._items[#self._items + 1] = { sql = text, params = values, count = count }
  return self
end

--- As `query`.
--- Complexity: time O(n), space O(n)
--- n length of the statement and size of the parameters
---@param text string
---@param parameters? any[]|table<string, any>
---@return hecate.postgresql.Pipeline self
function Pipeline:execute(text, parameters) return self:query(text, parameters) end

--- Number of queued statements.
--- Complexity: time O(1), space O(1)
---@return integer
function Pipeline:length() return #self._items end

core.finalise(Pipeline)

--- Sends several statements at once and reads all their replies (*suspends*): `fn(pipeline)` queues them. An error
--- stops its statement only (inside a transaction, a failed statement makes the following ones fail with SQLSTATE
--- `25P02` until the rollback). Returns the list of the results in order: a `ResultSet`, or the error the statement
--- raised (a value, not raised). A failure of the transport closes the connection and is raised.
--- Complexity: time O(n), space O(n + m)
--- n total length of the statements and size of the parameters
--- m number of values of the results
---@async
---@param fn fun(pipeline: hecate.postgresql.Pipeline)
---@return (hecate.sql.ResultSet|hecate.sql.DatabaseError|hecate.core.Error)[] results
function Connection:pipeline(fn)
  local pipeline = Pipeline()
  fn(pipeline)
  local results, items, places = {}, {}, {}
  for index, item in ipairs(pipeline._items) do
    local ok, encoded = pcall(encode, item.params, item.count)
    if ok then
      items[#items + 1] = { sql = item.sql, params = encoded, count = item.count }
      places[#items] = index
    else
      results[index] = encoded
    end
  end
  if #items == 0 then return results end
  self:_guarded(function()
    for k, reply in ipairs(self:_call("pipeline", items)) do
      if reply.error then
        results[places[k]] = errors.of(reply.error)
        if errors.fatal(reply.error) then self:close() end
      else
        results[places[k]] = result_set(reply.result)
      end
    end
  end)
  return results
end

Connection.Statement = Statement --[[@as hecate.postgresql.Statement]]
Connection.Pipeline = Pipeline --[[@as hecate.postgresql.Pipeline]]

return core.finalise(Connection)
