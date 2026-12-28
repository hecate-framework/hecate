-- A session with a PostgreSQL server: transport security, startup, authentication, and (further down) the
-- query protocols. One exchange at a time: each request holds the connection until the server's `ReadyForQuery`, so
-- the replies always match the requests. A failure of the transport, a cancellation or a violation of the protocol
-- closes the connection, because the stream can no longer be matched to requests; a server error does not (the exchange
-- is drained to `ReadyForQuery` first).
global <const> require, type, error, pcall, ipairs, pairs, table, string, tostring, tonumber, math, next, select

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local sql = require("hecate.sql")
local messages = require("hecate.postgresql.messages")
local errors = require("hecate.postgresql.errors")
local scram = require("hecate.postgresql.scram")
local codecs = require("hecate.postgresql.codecs")
local Input = require("hecate.postgresql.input")
local Notification = require("hecate.postgresql.events").Notification
local log = require("hecate.log")
local transactions = sql.transaction

local AuthenticationError = errors.AuthenticationError
local ProtocolViolationError = errors.ProtocolViolationError
local AUTH = messages.AUTH
local NULL = sql.NULL
local ArgumentError = core.ArgumentError

--- The transaction status the server reports with each `ReadyForQuery`.
---@alias hecate.postgresql.TransactionStatus "idle"|"transaction"|"failed"
local STATUS = { I = "idle", T = "transaction", E = "failed" }

--- A session. Concurrent computations may share one: each exchange holds it until its replies are read.
---@class hecate.postgresql.Connection
---@field private _stream hecate.net.Stream
---@field private _reader hecate.postgresql.Input
---@field private _lock hecate.reactor.Mutex
---@field private _closed boolean
---@field private _parameters table<string, string>
---@field private _status string  the last `ReadyForQuery` status byte
---@field Statement hecate.postgresql.Statement
---@field Pipeline hecate.postgresql.Pipeline
---@overload fun(stream: hecate.net.Stream, options: table): hecate.postgresql.Connection
local Connection = core.class("Connection", nil, { implements = { sql.Connection } })

--- Wraps an established stream. Prefer `postgresql.connect`, or `Connection.establish` for a stream of your own.
---@param stream hecate.net.Stream
---@param options table
---@private
function Connection:init(stream, options)
  self._stream = stream
  self._options = options
  self._reader = Input(net.BufferedReader(stream))
  self._lock = reactor.Mutex()
  self._closed = false
  self._parameters = {}
  self._status = "I"
  self._max_message = options.max_message_size
  self._max_rows = options.max_rows
  self._on_notice = options.on_notice
  self._on_notification = options.on_notification
  self._notifications, self._dropped = {}, 0
  self._secure = options.secure == true
  self._cache, self._tick, self._to_close, self._counter = {}, 0, {}, 0
  -- The limits of pgJDBC (`preparedStatementCacheQueries`, `preparedStatementCacheSizeMiB`): a number and a size.
  self._cache_size = options.statement_cache_size or 256
  self._cache_bytes = options.statement_cache_bytes or 5 * 1024 * 1024
end

-- ---------------------------------------------------------------------------------------------------------------
-- Reading

--- Reads the next message the caller must handle. The asynchronous messages that may arrive at any time (PostgreSQL
--- documentation, "Asynchronous Operations") are handled here: `ParameterStatus` updates the parameters of the session,
--- `NoticeResponse` goes to `on_notice`, `NotificationResponse` to `on_notification` or the queue.
---@async
---@return string tag
---@return table message
---@private
function Connection:_read()
  while true do
    local tag, message = messages.read(self._reader, self._max_message)
    if tag == "S" then
      self._parameters[message.name] = message.value
    elseif tag == "N" then
      if self._on_notice then self._on_notice(errors.notice_of(message)) end
    elseif tag == "A" then
      self:_notified(message)
    else
      return tag, message
    end
  end
end

---@param message { pid: integer, channel: string, payload: string }
---@private
function Connection:_notified(message)
  local notification = Notification(message.pid, message.channel, message.payload)
  if self._on_notification then
    self._on_notification(notification)
  else
    local queue = self._notifications
    if #queue >= (self._options.max_queued_notifications or 1024) then
      table.remove(queue, 1)
      self:_dropped_notification()
    end
    queue[#queue + 1] = notification
  end
end

-- How many dropped notifications pass between two warnings, so that a flood of notifications is not a flood of log.
local DROP_REPORT_EVERY = 1000

--- Counts a notification the full queue dropped, and warns at the first and then every thousandth. Neither the channel
--- nor the payload is logged (OQ-111). Logging never raises.
---@private
function Connection:_dropped_notification()
  self._dropped = self._dropped + 1
  if self._dropped % DROP_REPORT_EVERY ~= 1 then return end
  local logger = self._options.logger or log.default()
  pcall(logger.log, logger, "warning", "postgresql.notification_dropped",
    { dropped = self._dropped, limit = self._options.max_queued_notifications or 1024 })
end

---@param message string  the bytes to send
---@async
---@private
function Connection:_send(message) self._stream:write(message) end

-- ---------------------------------------------------------------------------------------------------------------
-- Startup and authentication

---@param reason string
---@param message string
---@param context? table
local function refuse(reason, message, context)
  local c = context or {}
  c.reason = reason
  error(AuthenticationError({ message = "postgresql: " .. message, context = c }), 0)
end

--- Answers the server's authentication requests until `AuthenticationOk`.
---@async
---@param first table  the first `Authentication` message
---@private
function Connection:_authenticate(first)
  local options = self._options
  local message = first
  local session, verified
  while true do
    local code = message.code
    if code == AUTH.OK then
      if session and not verified then
        refuse("server_not_verified", "the server finished the login without proving that it knows the verifier",
          { method = "scram-sha-256" })
      end
      return
    elseif code == AUTH.CLEARTEXT_PASSWORD then
      if options.password == nil then refuse("password_required", "the server asks for a password and none was given") end
      if not (self._secure or options.allow_cleartext_auth) then
        refuse("cleartext_refused", "the server asks for the password in clear text on a connection that is not encrypted: use tls,"
          .. " or set allow_cleartext_auth = true", { method = "password" })
      end
      self:_send(messages.password(options.password))
    elseif code == AUTH.MD5_PASSWORD then
      refuse("unsupported_method", "the server asks for md5 password authentication, which is not supported (it needs MD5, OQ-45):"
        .. " use scram-sha-256 (password_encryption = scram-sha-256 and a new password)", { method = "md5" })
    elseif code == AUTH.SASL then
      if options.password == nil then refuse("password_required", "the server asks for a password and none was given") end
      local offered = false
      for _, name in ipairs(message.mechanisms) do if name == scram.MECHANISM then offered = true end end
      if not offered then
        refuse("unsupported_method", "the server offers no SASL mechanism this driver supports (it supports SCRAM-SHA-256)",
          { method = "sasl" })
      end
      session = scram.Session(options.password, { max_iterations = options.max_scram_iterations })
      self:_send(messages.sasl_initial_response(scram.MECHANISM, session:first()))
    elseif code == AUTH.SASL_CONTINUE then
      if not session then error(ProtocolViolationError("postgresql: SASLContinue without a SASL exchange"), 0) end
      self:_send(messages.sasl_response(session:final(message.data)))
    elseif code == AUTH.SASL_FINAL then
      if not session then error(ProtocolViolationError("postgresql: SASLFinal without a SASL exchange"), 0) end
      session:verify(message.data)
      verified = true
    else
      refuse("unsupported_method", ("the server asks for an authentication method this driver does not support (code %d: Kerberos,"
        .. " GSSAPI or SSPI)"):format(code), { method = "code " .. code })
    end
    local tag, next_message = self:_read()
    if tag == "E" then error(errors.from_response(next_message), 0) end
    if tag ~= "R" then error(ProtocolViolationError("postgresql: expected an authentication message during login"), 0) end
    message = next_message
  end
end

-- The largest backend message accepted before the first `ReadyForQuery`.
local STARTUP_MAX_MESSAGE = 64 * 1024

--- Sends the startup message, authenticates and reads the session parameters up to the first `ReadyForQuery`.
---@async
---@package
function Connection:_startup()
  local options = self._options
  -- UTF-8 text, ISO dates and standard-conforming strings are what the codecs and the translators of `hecate.sql` rely on.
  local parameters = { user = options.user, client_encoding = "UTF8", application_name = options.application_name,
    database = options.database, DateStyle = "ISO, MDY", standard_conforming_strings = "on" }
  for name, value in pairs(options.parameters or {}) do parameters[name] = value end
  self:_send(messages.startup(parameters))
  -- Until the first `ReadyForQuery` the server is not yet trusted with a large allocation: only small messages are accepted.
  local configured = self._max_message
  self._max_message = math.min(configured or STARTUP_MAX_MESSAGE, STARTUP_MAX_MESSAGE)
  local authenticated = false
  while true do
    local tag, message = self:_read()
    if tag == "R" then
      if authenticated then
        error(ProtocolViolationError({ message = "postgresql: an authentication message after AuthenticationOk",
          context = { tag = tag } }), 0)
      end
      self:_authenticate(message)
      authenticated = true
    elseif tag == "K" then
      self._pid, self._secret = message.pid, message.secret
    elseif tag == "Z" then
      self._status = message.status
      self._max_message = configured
      -- The password is not needed once logged in: do not keep it in memory for the life of the session.
      self._options.password = nil
      if self._parameters.client_encoding ~= "UTF8" then
        error(sql.ConnectionError({ message = "postgresql: the server did not accept the client encoding UTF8",
          context = { reason = "client_encoding" } }), 0)
      end
      return
    elseif tag == "E" then
      error(errors.from_response(message), 0)
    elseif tag == "v" then
      -- The server speaks an older minor version or does not know a protocol option: this driver asks for neither.
    else
      error(ProtocolViolationError({ message = "postgresql: unexpected " .. (messages.name_of(tag) or tag) .. " message during startup",
        context = { tag = tag } }), 0)
    end
  end
end

--- Negotiates TLS on `stream` (PostgreSQL documentation, "SSL Session Encryption"): sends `SSLRequest`, reads the single
--- answer byte, and runs the TLS handshake on `S`. Returns the stream to use and whether it is encrypted. The byte is read
--- from the transport itself, one byte at a time, so that nothing the peer sent after it is taken for protocol data before the
--- handshake (CVE-2021-23222).
---@async
---@param stream hecate.net.Stream
---@param options table
---@return hecate.net.Stream stream
---@return boolean secure
local function negotiate_tls(stream, options)
  local mode = options.tls
  if mode == false or mode == nil then return stream, false end
  stream:write(messages.ssl_request())
  local answer = stream:read(1)
  if answer == "N" then
    if mode == "prefer" then return stream, false end
    stream:close()
    error(sql.ConnectionError({ message = "postgresql: the server does not support TLS, which was required",
      context = { reason = "tls_unsupported" } }), 0)
  elseif answer ~= "S" then
    stream:close()
    error(ProtocolViolationError({ message = "postgresql: the answer to the TLS request is neither S nor N",
      context = { reason = "bad_ssl_answer" } }), 0)
  end
  local upgrade = options.tls_upgrade
  if upgrade then return upgrade(stream), true end
  local given = type(mode) == "table" and mode or {}
  local config = given.tls_config or net.tls.client_config({ ca_pem = given.ca_pem, system_roots = given.system_roots,
    cert_pem = given.cert_pem, key_pem = given.key_pem })
  return net.tls.connect(stream, given.server_name or options.host, config, { handshake_timeout = given.handshake_timeout }), true
end

--- Opens a session on `stream`, which it owns from now on (closed when anything fails): negotiates TLS when `options.tls`
--- asks for it, sends the startup message and logs in. `options` are the validated options of `postgresql.connect`.
---@async
---@param stream hecate.net.Stream
---@param options table
---@return hecate.postgresql.Connection
function Connection.establish(stream, options)
  local ok, result = pcall(function()
    local secured, secure = negotiate_tls(stream, options)
    local connection = Connection(secured, { secure = secure, user = options.user, password = options.password,
      database = options.database, application_name = options.application_name, parameters = options.parameters,
      allow_cleartext_auth = options.allow_cleartext_auth, max_scram_iterations = options.max_scram_iterations,
      max_message_size = options.max_message_size, max_rows = options.max_rows, on_notice = options.on_notice,
      on_notification = options.on_notification, host = options.host, port = options.port, tls = options.tls,
      opener = options.opener, tls_upgrade = options.tls_upgrade, logger = options.logger,
      max_queued_notifications = options.max_queued_notifications, statement_cache_size = options.statement_cache_size,
      statement_cache_bytes = options.statement_cache_bytes })
    stream = secured
    local started, failure = pcall(connection._startup, connection)
    if not started then
      connection:_abandon()
      error(failure, 0)
    end
    return connection
  end)
  if not ok then
    stream:close()
    error(result, 0)
  end
  return result
end

-- ---------------------------------------------------------------------------------------------------------------
-- State

--- The run-time parameters the server reported (`server_version`, `client_encoding`, `TimeZone`, ...), kept current as
--- the server announces changes. Returns a copy.
---@return table<string, string>
function Connection:parameters()
  local copy = {}
  for name, value in pairs(self._parameters) do copy[name] = value end
  return copy
end

--- One run-time parameter as last reported, or `nil`.
---@param name string
---@return string|nil
function Connection:parameter(name) return self._parameters[name] end

--- The version of the server as it reports it (`16.2`, `15.5 (Debian 15.5-1.pgdg120+1)`).
---@return string|nil
function Connection:server_version() return self._parameters.server_version end

--- The process identifier of the backend serving this session.
---@return integer|nil
function Connection:backend_pid() return self._pid end

--- The transaction status of the last `ReadyForQuery`: `"idle"`, `"transaction"` or `"failed"` (a transaction that errored and awaits a
--- rollback).
---@return hecate.postgresql.TransactionStatus
function Connection:transaction_status() return STATUS[self._status] end

--- Whether the connection is encrypted with TLS.
---@return boolean
function Connection:is_secure() return self._secure end

---@return boolean
function Connection:is_closed() return self._closed end

--- Marks the connection closed and closes the stream now, without a `Terminate` message.
---@package
function Connection:_abandon()
  self._closed = true
  self._stream:close()
end

--- Closes the connection (idempotent, never suspends), without a goodbye (`<close>` does the same: it sends no `Terminate`): the server ends a session whose client vanished
--- when it is idle, and rolls back one in a transaction. Use `terminate` to say goodbye.
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._stream:close()
end

--- Sends `Terminate` (PostgreSQL documentation, "Termination") and closes the connection (*suspends*). Failures are ignored: the
--- connection is closed either way.
---@async
function Connection:terminate()
  if self._closed then return end
  self._closed = true
  local stream = self._stream
  if self._status == "I" and not self._lock:is_locked() then pcall(reactor.shield, 1, stream.write, stream, messages.terminate()) end
  stream:close()
end

--- Closes the connection when a `<close>` variable goes out of scope; as `close`, it sends no `Terminate`.
function Connection:__close() self:close() end

-- ---------------------------------------------------------------------------------------------------------------
-- Exchanges

---@package
function Connection:_check_open()
  if self._closed then error(core.StateError("postgresql: the connection is closed"), 0) end
end

local function violation(message, context)
  error(ProtocolViolationError({ message = "postgresql: " .. message, context = context }), 0)
end

--- Applies one reply of a batch to `state`; returns true at `ReadyForQuery`.
---@async
---@param tag string
---@param message table
---@param state table
---@return boolean finished
---@private
function Connection:_absorb(tag, message, state)
  if tag == "Z" then
    self._status = message.status
    return true
  elseif tag == "T" then
    if state.describing then
      state.fields = message.fields
    else
      local formats = {}
      for i, field in ipairs(message.fields) do formats[i] = field.format end
      state.current = { fields = message.fields, formats = formats, rows = {} }
    end
  elseif tag == "D" then
    local current = state.current
    if not current then violation("a DataRow without a RowDescription", { tag = tag }) end
    if state.max_rows then
      state.row_count = (state.row_count or 0) + 1
      if state.row_count > state.max_rows then
        violation("a result exceeds max_rows", { reason = "max_rows", max_rows = state.max_rows })
      end
    end
    if #message ~= #current.fields then violation("a DataRow does not match its RowDescription", { reason = "row_width" }) end
    local row = {}
    for i, field in ipairs(current.fields) do
      local ok, value = pcall(codecs.decode, field.type_oid, current.formats[i] or 0, message[i])
      if not ok then current.failure = current.failure or codecs.decode_failure(field.type_oid, value) end
      row[i] = value
    end
    current.rows[#current.rows + 1] = row
  elseif tag == "C" then
    local result = state.current or { rows = {} }
    result.tag = message.command_tag
    state.results[#state.results + 1] = result
    state.current = nil
  elseif tag == "I" then
    state.results[#state.results + 1] = { rows = {}, tag = "" }
  elseif tag == "E" then
    state.error = state.error or message
  elseif tag == "t" then
    state.parameter_oids = message.oids
  elseif tag == "1" or tag == "2" or tag == "3" or tag == "n" or tag == "s" or tag == "d" or tag == "c" then
    -- ParseComplete, BindComplete, CloseComplete, NoData, PortalSuspended, and the data of a COPY we refuse
  elseif tag == "G" then
    state.copy_refused = "COPY FROM STDIN"
    self:_send(messages.copy_fail("COPY needs copy_from"))
  elseif tag == "H" then
    state.copy_refused = "COPY TO STDOUT"
  else
    violation("unexpected " .. (messages.name_of(tag) or tag) .. " message in a reply", { tag = tag })
  end
  return false
end

--- Reads the replies of one batch up to `ReadyForQuery` (PostgreSQL documentation, "Simple Query" and "Extended Query": after an
--- error the server skips to the `Sync`, so reading to `ReadyForQuery` always resynchronises). Server errors are recorded in
--- `state.error` (the first one), not raised: the stream is in step again when they are.
---@async
---@param state table
---@return table state
---@private
function Connection:_drain(state)
  while true do
    if state.current then self._reader:read_rows(state.current, state, self._max_message) end
    local tag, message = self:_read()
    if self:_absorb(tag, message, state) then return state end
  end
end

-- Seconds allowed to tell the server to cancel the statement of a call that was cancelled.
local CANCEL_TIMEOUT = 5

local function interrupted(failure)
  return core.is_instance_of(failure, core.CancellationError) or core.is_instance_of(failure, core.DeadlineExceededError)
end

--- Closes the connection after an exchange failed part way. When the caller was cancelled or its deadline expired, the
--- server is first asked to cancel the statement, which would otherwise run to its end: under a shield, and for at most
--- five seconds, after which the failure reaches the caller as before.
---@async
---@param failure any  what stopped the exchange
---@private
function Connection:_interrupt(failure)
  if interrupted(failure) and not self._closed then pcall(reactor.shield, CANCEL_TIMEOUT, self.cancel, self) end
  if not self._closed then self:_abandon() end
end

--- Sends `wire` and reads its replies, holding the connection. A failure of the transport, a cancellation or a
--- violation of the protocol closes the connection (a cancellation also cancels the statement on the server); a server
--- error is raised after the exchange is drained.
---@async
---@param wire string
---@param state? table
---@return table state
---@private
function Connection:_exchange(wire, state)
  self:_check_open()
  state = state or {}
  state.results = state.results or {}
  state.max_rows = state.max_rows or self._max_rows
  local permit <close> = self._lock:lock()
  self:_check_open()
  local ok, failure = pcall(function()
    self:_send(wire)
    return self:_drain(state)
  end)
  if not ok then
    self:_interrupt(failure)
    error(failure, 0)
  end
  self:_raise_pending(state)
  return state
end

--- The error of a server response, as the error to raise; closes the connection when the server ended the session (FATAL, PANIC).
---@param fields table
---@return hecate.sql.DatabaseError
---@private
function Connection:_server_error(fields)
  local severity = fields.severity_nonlocalized or fields.severity
  if severity == "FATAL" or severity == "PANIC" then self:_abandon() end
  return errors.from_response(fields)
end

--- Raises what an exchange recorded: a refused COPY, then the server's error.
---@param state table
---@private
function Connection:_raise_pending(state)
  if state.copy_refused then
    error(ArgumentError("postgresql: " .. state.copy_refused .. " is not a query: use copy_from or copy_to"), 0)
  end
  if state.error then error(self:_server_error(state.error), 0) end
end

local AFFECTING = { INSERT = true, UPDATE = true, DELETE = true, MERGE = true, COPY = true }

--- The `ResultSet` of one result of an exchange.
---@param result table
---@return hecate.sql.ResultSet
local function result_set(result)
  if result.failure then error(result.failure, 0) end
  local fields = result.fields or {}
  local columns = {}
  for i, field in ipairs(fields) do
    columns[i] = { name = field.name, type = codecs.type_name(field.type_oid) }
  end
  local affected = 0
  local verb, count = (result.tag or ""):match("^(%u+) .-(%d+)$")
  if verb and AFFECTING[verb] then affected = math.tointeger(tonumber(count)) or 0 end
  return sql.ResultSet({ columns = columns, rows = result.rows, affected = affected })
end

---@param state table
---@return hecate.sql.ResultSet
local function last_result(state)
  local result = state.results[#state.results]
  if not result then return sql.ResultSet({ columns = {}, rows = {} }) end
  return result_set(result)
end

--- Runs `text` with the simple query protocol (no parameters; several statements allowed; results in text format). The result
--- is the one of the last statement.
---@async
---@param text string
---@return hecate.sql.ResultSet
---@private
function Connection:_simple(text)
  local wire = messages.query(text)
  return last_result(self:_exchange(wire))
end

-- Prepared statements ------------------------------------------------------------------------------------------

---@return string
function Connection:_next_name()
  self._counter = self._counter + 1
  return "hecate_s" .. self._counter
end

--- Prepares `text` on the server under `name` (`Parse`, `Describe`, `Sync`) and returns what the server says about it.
---@async
---@param name string
---@param text string
---@return table entry  `{ name, oids, fields, formats }`
---@private
function Connection:_parse(name, text)
  local parts = {}
  for _, closing in ipairs(self._to_close) do parts[#parts + 1] = messages.close("S", closing) end
  parts[#parts + 1] = messages.parse(name, text, {})
  parts[#parts + 1] = messages.describe("S", name)
  parts[#parts + 1] = messages.sync()
  local state = self:_exchange(table.concat(parts), { describing = true })
  self._to_close = {}
  local fields = state.fields
  local formats = {}
  if fields then for i, field in ipairs(fields) do formats[i] = codecs.result_format(field.type_oid) end end
  return { name = name, oids = state.parameter_oids or {}, fields = fields, formats = formats }
end

--- The prepared statement of `text` from the cache of the session (prepared on first use; the least recently used is
--- forgotten beyond `statement_cache_size` statements or `statement_cache_bytes` bytes).
---@async
---@param text string
---@return table entry
---@private
function Connection:_cached(text)
  self._tick = self._tick + 1
  local entry = self._cache[text]
  if entry then
    entry.used = self._tick
    return entry
  end
  entry = self:_parse(self:_next_name(), text)
  self:_remember(text, entry)
  return entry
end

-- An estimate of what a cached statement holds on the client: its text, the names of its attributes and a fixed cost for
-- each attribute and parameter.
local function footprint(text, entry)
  local bytes = #text + 16 * #entry.oids
  for _, field in ipairs(entry.fields or {}) do bytes = bytes + #field.name + 64 end
  return bytes
end

--- Puts a prepared statement in the cache and forgets the least recently used while the cache holds more than
--- `statement_cache_size` statements or `statement_cache_bytes` bytes. The statement just added stays, whatever its size:
--- it is about to be run.
---@param text string
---@param entry table
---@private
function Connection:_remember(text, entry)
  self._tick = self._tick + 1
  entry.used, entry.bytes = self._tick, footprint(text, entry)
  self._cache[text] = entry
  while true do
    local count, bytes, oldest, oldest_text = 0, 0, nil, nil
    for key, candidate in pairs(self._cache) do
      count, bytes = count + 1, bytes + candidate.bytes
      if candidate ~= entry and (not oldest or candidate.used < oldest.used) then oldest, oldest_text = candidate, key end
    end
    if not oldest or not oldest_text or (count <= self._cache_size and bytes <= self._cache_bytes) then return end
    self._cache[oldest_text] = nil
    self._to_close[#self._to_close + 1] = oldest.name
  end
end

--- Binds `values` to a prepared `entry` and executes it (`Bind`, `Execute`, `Sync`).
---@async
---@param entry table
---@param values any[]
---@return hecate.sql.ResultSet
---@package
function Connection:_run(entry, values)
  if #values ~= #entry.oids then
    error(ArgumentError(("postgresql: the statement takes %d parameter(s), %d given"):format(#entry.oids, #values)), 0)
  end
  local bytes, formats = {}, {}
  for i = 1, #entry.oids do bytes[i], formats[i] = codecs.encode(values[i], entry.oids[i]) end
  local parts = {}
  for _, closing in ipairs(self._to_close) do parts[#parts + 1] = messages.close("S", closing) end
  parts[#parts + 1] = messages.bind("", entry.name, formats, bytes, entry.formats)
  parts[#parts + 1] = messages.execute("", 0)
  parts[#parts + 1] = messages.sync()
  local state = { results = {}, max_rows = self._max_rows, row_count = 0 }
  if entry.fields then state.current = { fields = entry.fields, formats = entry.formats, rows = {} } end
  state = self:_exchange(table.concat(parts), state)
  self._to_close = {}
  return last_result(state)
end

-- The server forgot the statement (`DISCARD ALL`, a failover to a pooler) or its result type changed (a `SELECT *` after
-- an `ALTER TABLE`): prepare again, once, when no transaction is aborted by it.
local function stale(err)
  if not core.is_instance_of(err, sql.DatabaseError) then return false end
  local sqlstate = err.context and err.context.sqlstate
  return sqlstate == "26000" or (sqlstate == "0A000" and err.message:find("cached plan must not change result type", 1, true) ~= nil)
end

---@async
---@param text string  the statement with `$n` placeholders
---@param values any[]
---@return hecate.sql.ResultSet
---@private
function Connection:_extended(text, values)
  for attempt = 1, 2 do
    local entry = self:_cached(text)
    local ok, result = pcall(self._run, self, entry, values)
    if ok then return result end
    if attempt == 2 or not stale(result) or self._status ~= "I" or self._closed then error(result, 0) end
    self._cache[text] = nil
    self._to_close[#self._to_close + 1] = entry.name
  end
  error("unreachable", 0)
end

--- Translates uniform placeholders and binds the parameters; returns the text for the server and the list of values.
---@param text string
---@param parameters table
---@return string text
---@return any[] values
local function bind_parameters(text, parameters)
  local translated, order = sql.translate_placeholders(text, "dollar")
  if #order == 0 and #parameters > 0 and text:find("%$%d") then
    -- native `$n` text (what the dialect translator of `hecate.sql` produces): the values are bound in order
    local highest = 0
    for n in text:gmatch("%$(%d+)") do highest = math.max(highest, tonumber(n)) end
    if highest ~= #parameters then
      error(ArgumentError(("postgresql: the statement takes %d parameter(s), %d given"):format(highest, #parameters)), 0)
    end
    for i = 1, highest do order[i] = i end
  end
  if #parameters > 0 and #parameters ~= #order then
    error(ArgumentError(("postgresql: the statement takes %d parameter(s), %d given"):format(#order, #parameters)), 0)
  end
  return translated, sql.bind(order, parameters)
end

--- Sends a statement and returns its result set (*suspends*). Without parameters the simple query protocol is used (several
--- statements may be given; the result is the last one's); with parameters, the extended protocol: the statement is
--- prepared on first use and cached in the session, and the parameters are bound, never interpolated, in the format of
--- the type the server inferred. The placeholders are `$n` (positional list) or `:name` (a table of names); `sql.NULL`
--- binds NULL. An expression tree of `hecate.query` is translated first (`hecate.sql.dialect`).
---
--- Raises the `hecate.sql` error of the SQLSTATE the server reported, `hecate.core.ArgumentError` for a parameter that
--- does not fit its type or a wrong count (before anything is sent), and closes the connection on a failure of the
--- transport or a cancellation.
---@async
---@param text string|hecate.query.Node
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Connection:query(text, parameters)
  if sql.dialect.is_expression(text) then return sql.dialect.run(self, text --[[@as hecate.query.Node]], "query") end
  if type(text) ~= "string" then error(ArgumentError("postgresql: the statement must be a string"), 2) end
  if parameters == nil or next(parameters) == nil then return self:_simple(text) end
  local translated, values = bind_parameters(text, parameters)
  return self:_extended(translated, values)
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

--- A prepared statement of the session, reusable until closed.
---@class hecate.postgresql.Statement
---@overload fun(connection: hecate.postgresql.Connection, entry: table, order: (integer|string)[]): hecate.postgresql.Statement
local Statement = core.class("Statement", nil, { implements = { sql.Statement } })

---@param connection hecate.postgresql.Connection
---@param entry table
---@param order (integer|string)[]
function Statement:init(connection, entry, order)
  self._connection, self._entry, self._order, self._closed = connection, entry, order, false
end

---@return string[]
function Statement:_values(parameters)
  if self._closed then error(core.StateError("postgresql: the statement is closed"), 3) end
  parameters = parameters or {}
  if #parameters > 0 and #parameters ~= #self._order then
    error(ArgumentError(("postgresql: the statement takes %d parameter(s), %d given"):format(#self._order, #parameters)), 3)
  end
  return sql.bind(self._order, parameters)
end

--- Executes the statement with `parameters` (*suspends*).
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:execute(parameters) return self._connection:_run(self._entry, self:_values(parameters)) end

--- As `execute`.
---@async
---@param parameters? any[]|table<string, any>
---@return hecate.sql.ResultSet
function Statement:query(parameters) return self._connection:_run(self._entry, self:_values(parameters)) end

--- Closes the statement; the server forgets it with the next exchange of the connection (never suspends).
function Statement:close()
  if self._closed then return end
  self._closed = true
  local connection = self._connection
  if not connection:is_closed() then connection._to_close[#connection._to_close + 1] = self._entry.name end
end

function Statement:__close() self:close() end

core.finalise(Statement)

--- Prepares `text` now (*suspends*), so that a syntax error is raised here, and returns the statement.
---@async
---@param text string
---@return hecate.postgresql.Statement
function Connection:prepare(text)
  if type(text) ~= "string" then error(ArgumentError("postgresql: the statement must be a string"), 2) end
  local translated, order = sql.translate_placeholders(text, "dollar")
  local entry = self:_parse(self:_next_name(), translated)
  return Statement(self, entry, order)
end

--- Runs `fn(tx)` in a transaction: `BEGIN`, then `COMMIT`, or `ROLLBACK` when `fn` raises; a nested call is a savepoint
--- (`hecate.sql.transaction`).
---@async
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function Connection:transaction(fn, options) return transactions(self, fn, options) end

--- The descriptor of the session: `{ dialect = "postgresql", version, capabilities }`. `version` is the server's
--- `server_version`.
---@return { dialect: string, version: string|nil, capabilities: table }
function Connection:descriptor()
  return { dialect = "postgresql", version = self._parameters.server_version,
    capabilities = { returning = true, prepared_statements = true, savepoints = true, copy = true, listen_notify = true } }
end

--- Whether the server answers (*suspends*): an empty query, which costs one round trip and no planning. Never raises.
---@async
---@return boolean
function Connection:ping()
  if self._closed then return false end
  local ok = pcall(self._simple, self, "")
  return ok
end

--- Restores the state of the session for the next user (the pool calls it when the connection comes back): rolls back a
--- transaction left open, then `DISCARD ALL` (prepared statements, temporary tables, session parameters, listeners), and
--- forgets the statement cache.
---@async
function Connection:reset()
  self:_check_open()
  if self._status ~= "I" then self:_simple("ROLLBACK") end
  self:_simple("DISCARD ALL")
  self._cache, self._to_close, self._notifications = {}, {}, {}
end

-- ---------------------------------------------------------------------------------------------------------------
-- COPY

local COPY_BUFFER = 64 * 1024

--- Reads the answer to a `COPY` statement: the expected response (`G` or `H`), or the error that replaces it, after which
--- the exchange is drained so that the session is usable.
---@async
---@param expected string
---@param state table
---@private
function Connection:_await_copy(expected, state)
  local tag, message = self:_read()
  if tag == expected then return message end
  if tag == "E" then
    state.error = message
    self:_drain(state)
    self:_raise_pending(state)
  end
  if tag == "W" then
    -- CopyBothResponse belongs to the replication protocol, which this driver does not speak: the stream cannot be resynchronised
    violation("unexpected CopyBothResponse message after a COPY statement", { tag = tag })
  end
  if tag == "G" or tag == "H" then
    -- the other direction: refuse it and leave the session in step
    if tag == "G" then self:_send(messages.copy_fail("COPY needs copy_to")) end
    self:_drain(state)
    error(ArgumentError(expected == "G" and "postgresql: copy_from needs a COPY ... FROM STDIN statement"
      or "postgresql: copy_to needs a COPY ... TO STDOUT statement"), 0)
  end
  violation("unexpected " .. (messages.name_of(tag) or tag) .. " message after a COPY statement", { tag = tag })
end

--- Runs `body` under the connection's lock with the `abandon on transport failure` rule shared by the exchanges.
---@async
---@param body fun(): any, any
---@return any
---@return any
---@private
function Connection:_guarded(body)
  self:_check_open()
  local permit <close> = self._lock:lock()
  self:_check_open()
  local ok, a, b = pcall(body)
  if not ok then
    if not (core.is_instance_of(a, sql.DatabaseError) or core.is_instance_of(a, ArgumentError)) then self:_interrupt(a) end
    error(a, 0)
  end
  return a, b
end

--- Loads data into a table with `COPY ... FROM STDIN` (*suspends*): `source` is a list of strings or a function that returns the
--- next chunk (a string, any length, rows may be split anywhere) and `nil` at the end. Returns the number of rows the server
--- reports. If the source raises, the load is aborted on the server (`CopyFail`, nothing is loaded), the session stays usable and
--- the source's error is raised. The format of the chunks is the one of the statement (text, CSV or binary).
---@async
---@param statement string  `COPY table (a, b) FROM STDIN` and its options
---@param source string[]|fun(): string|nil
---@return integer rows
function Connection:copy_from(statement, source)
  if type(statement) ~= "string" then error(ArgumentError("postgresql: the statement must be a string"), 2) end
  local next_chunk = source
  if type(source) == "table" then
    local index = 0
    next_chunk = function() index = index + 1 return source[index] end
  elseif type(source) ~= "function" then
    error(ArgumentError("postgresql: the source of copy_from is a list of strings or a function"), 2)
  end
  local rows, source_failure = self:_guarded(function()
    local state = { results = {}, max_rows = self._max_rows, row_count = 0 }
    self:_send(messages.query(statement))
    self:_await_copy("G", state)
    local buffer, size = {}, 0
    local function flush()
      if size > 0 then
        self:_send(table.concat(buffer))
        buffer, size = {}, 0
      end
    end
    local failure
    while true do
      local ok, chunk = pcall(next_chunk --[[@as function]])
      if not ok then
        -- a cancellation or an expired deadline is not a failure of the source: the exchange is abandoned by the guard
        if core.is_instance_of(chunk, core.CancellationError) or core.is_instance_of(chunk, core.DeadlineExceededError) then
          error(chunk, 0)
        end
        failure = chunk
        break
      end
      if chunk == nil then break end
      if type(chunk) ~= "string" then failure = ArgumentError("postgresql: a chunk of copy_from must be a string") break end
      if #chunk > 0 then
        buffer[#buffer + 1] = messages.copy_data(chunk)
        size = size + #chunk
        if size >= COPY_BUFFER then flush() end
      end
    end
    flush()
    if failure ~= nil then
      self:_send(messages.copy_fail("the source of the data failed"))
      self:_drain(state)
      return nil, failure -- the session is in step: the source's own error is raised below, outside the guard
    end
    self:_send(messages.copy_done())
    self:_drain(state)
    self:_raise_pending(state)
    local result = state.results[#state.results]
    local count = result and result.tag and result.tag:match("^COPY (%d+)$")
    return count and math.tointeger(tonumber(count)) or 0
  end)
  if source_failure ~= nil then error(source_failure, 0) end
  return rows
end

--- Reads a table or a query with `COPY ... TO STDOUT` (*suspends*): `sink(chunk)` is called with each chunk the server sends
--- (a chunk is one row in the text and CSV formats). Without a sink the chunks are returned in a list. Returns the number of
--- rows the server reports. If the sink raises, the rest of the stream is read and dropped, the session stays usable and the
--- sink's error is raised.
---@async
---@param statement string  `COPY table TO STDOUT` or `COPY (SELECT ...) TO STDOUT`
---@param sink? fun(chunk: string)
---@return integer rows
---@return string[]|nil chunks  when no sink was given
function Connection:copy_to(statement, sink)
  if type(statement) ~= "string" then error(ArgumentError("postgresql: the statement must be a string"), 2) end
  if sink ~= nil and type(sink) ~= "function" then error(ArgumentError("postgresql: the sink of copy_to is a function"), 2) end
  local chunks = not sink and {} or nil
  local count, collected = self:_guarded(function()
    local state = { results = {}, max_rows = self._max_rows, row_count = 0 }
    self:_send(messages.query(statement))
    self:_await_copy("H", state)
    local failure
    while true do
      local tag, message = self:_read()
      if tag == "d" then
        if failure == nil then
          if chunks then chunks[#chunks + 1] = message.data
          else
            local ok, err = pcall(sink --[[@as function]], message.data)
            if not ok then failure = err end
          end
        end
      elseif tag == "c" then
        -- end of the stream: the command's completion follows
      elseif self:_absorb(tag, message, state) then
        break
      end
    end
    if failure ~= nil then return nil, failure end
    self:_raise_pending(state)
    local result = state.results[#state.results]
    local rows = result and result.tag and result.tag:match("^COPY (%d+)$")
    return rows and math.tointeger(tonumber(rows)) or 0
  end)
  if collected ~= nil then error(collected, 0) end
  return count, chunks
end

-- ---------------------------------------------------------------------------------------------------------------
-- LISTEN / NOTIFY

--- Quotes a channel name as an identifier (ISO/IEC 9075-2, 5.4).
---@param name any
---@return string
local function identifier(name)
  if type(name) ~= "string" or name == "" or name:find("\0", 1, true) or #name > 63 then
    error(ArgumentError("postgresql: a channel name is a non-empty string of at most 63 bytes without NUL"), 3)
  end
  return '"' .. name:gsub('"', '""') .. '"'
end

--- Subscribes the session to a channel (`LISTEN`, *suspends*). The notifications arrive in `on_notification` or, without
--- it, in the queue read by `next_notification`. Use a connection of its own for listening: `next_notification` holds it while
--- it waits.
---@async
---@param channel string
function Connection:listen(channel) self:_simple("LISTEN " .. identifier(channel)) end

--- Ends a subscription (`UNLISTEN`, *suspends*).
---@async
---@param channel string
function Connection:unlisten(channel) self:_simple("UNLISTEN " .. identifier(channel)) end

--- Sends a notification (`pg_notify`, *suspends*): the channel and the payload are bound parameters, so the payload is never
--- written into SQL. The payload is at most 7999 bytes (the server's limit).
---@async
---@param channel string
---@param payload? string
function Connection:notify(channel, payload)
  if type(channel) ~= "string" then error(ArgumentError("postgresql: a channel name is a string"), 2) end
  self:query("SELECT pg_notify(?, ?)", { channel, payload or "" })
end

--- Waits for the next notification (*suspends*) and returns `{ pid, channel, payload }`, or `nil` when the connection was closed.
--- A queued notification is returned at once. Cancelling the wait (for example with `reactor.deadline`) loses nothing and keeps the
--- connection usable.
---@async
---@return hecate.postgresql.Notification|nil
function Connection:next_notification()
  local queue = self._notifications
  if #queue > 0 then return table.remove(queue, 1) end
  if self._closed then return nil end
  local permit <close> = self._lock:lock()
  while true do
    if #queue > 0 then return table.remove(queue, 1) end
    if self._closed then return nil end
    local ok, tag, message = pcall(messages.read, self._reader, self._max_message)
    if not ok then
      local failure = tag
      if core.is_instance_of(failure, core.CancellationError) or core.is_instance_of(failure, core.DeadlineExceededError) then
        error(failure, 0)
      end
      self:_abandon()
      error(failure, 0)
    end
    if tag == "A" then
      return Notification(message.pid, message.channel, message.payload)
    elseif tag == "S" then
      self._parameters[message.name] = message.value
    elseif tag == "N" then
      if self._on_notice then self._on_notice(errors.notice_of(message)) end
    elseif tag == "E" then
      local err = self:_server_error(message)
      self:_abandon()
      error(err, 0)
    else
      self:_abandon()
      violation("unexpected " .. (messages.name_of(tag) or tag) .. " message on an idle connection", { tag = tag })
    end
  end
end

-- ---------------------------------------------------------------------------------------------------------------
-- Cancellation

--- Asks the server to cancel the statement the session is running (PostgreSQL documentation, "Canceling Requests in Progress"):
--- a new connection to the same server carries a `CancelRequest` with the process identifier and the secret key of this
--- session (*suspends*). Call it from another computation while this one waits for a reply; the statement then fails with
--- SQLSTATE `57014` (the session stays usable). The request is best effort: the server never answers it. Returns whether the
--- request was delivered.
---@async
---@return boolean sent
function Connection:cancel()
  local options = self._options
  if self._closed or not self._pid or not options.opener then return false end
  local ok = pcall(function()
    local stream = options.opener()
    local negotiated, secured, encrypted = pcall(negotiate_tls, stream, options)
    if not negotiated then
      stream:close()
      error(secured, 0)
    end
    -- With `tls = "prefer"` the second connection may be refused TLS: the secret key never travels in clear text for a
    -- session that is encrypted.
    if self._secure and not encrypted then
      secured:close()
      error(sql.ConnectionError({ message = "postgresql: the cancel request could not be encrypted",
        context = { reason = "tls_unsupported" } }), 0)
    end
    local sent, failure = pcall(function()
      secured:write(messages.cancel_request(self._pid, self._secret))
      -- the server closes the connection when it has read the request
      reactor.deadline(5, function() while secured:read() ~= nil do end end)
    end)
    secured:close()
    if not sent and not core.is_instance_of(failure, core.NetworkError) and not core.is_instance_of(failure, core.DeadlineExceededError) then
      error(failure, 0)
    end
  end)
  return ok
end

-- ---------------------------------------------------------------------------------------------------------------
-- Pipelining

--- The statements queued by the function of `pipeline`.
---@class hecate.postgresql.Pipeline
---@overload fun(): hecate.postgresql.Pipeline
local Pipeline = core.class("Pipeline")

--- Creates an empty pipeline (made by `Connection:pipeline`).
function Pipeline:init() self._items = {} end

--- Queues a statement with its parameters (as `Connection:query`).
---@param text string
---@param parameters? any[]|table<string, any>
---@return hecate.postgresql.Pipeline self
function Pipeline:query(text, parameters)
  if type(text) ~= "string" then error(ArgumentError("postgresql: the statement must be a string"), 2) end
  local translated, values = text, {}
  if parameters ~= nil and next(parameters) ~= nil then translated, values = bind_parameters(text, parameters) end
  self._items[#self._items + 1] = { text = translated, values = values }
  return self
end

--- As `query`.
---@param text string
---@param parameters? any[]|table<string, any>
---@return hecate.postgresql.Pipeline self
function Pipeline:execute(text, parameters) return self:query(text, parameters) end

--- Number of queued statements.
---@return integer
function Pipeline:length() return #self._items end

core.finalise(Pipeline)

--- Sends the batch segments: reads `count` replies to `Sync`, one state per segment.
---@async
---@param count integer
---@param init? fun(index: integer): table  the initial fields of the state of segment `index`
---@return table[] segments
---@private
function Connection:_drain_batch(count, init)
  local segments = {}
  local function fresh()
    local state = init and init(#segments + 1) or {}
    state.results = {}
    state.max_rows = self._max_rows
    return state
  end
  local state = fresh()
  while #segments < count do
    if state.current then self._reader:read_rows(state.current, state, self._max_message) end
    local tag, message = self:_read()
    if self:_absorb(tag, message, state) then
      segments[#segments + 1] = state
      if #segments < count then state = fresh() end
    end
  end
  return segments
end

--- Sends several statements in one write and reads all their replies (*suspends*): `fn(pipeline)` queues them. Each statement has its
--- own `Sync`, so an error stops that statement only: the others run (inside a transaction, a failed statement makes the
--- following ones fail with SQLSTATE `25P02` until the rollback). Returns the list of the results in order: a `ResultSet`, or the
--- error the statement raised (a value, not raised). Statements not yet prepared are prepared in one extra round trip. A failure
--- of the transport closes the connection and is raised.
---@async
---@param fn fun(pipeline: hecate.postgresql.Pipeline)
---@return (hecate.sql.ResultSet|hecate.sql.DatabaseError|hecate.core.Error)[] results
function Connection:pipeline(fn)
  local pipeline = Pipeline()
  fn(pipeline)
  local items = pipeline._items
  if #items == 0 then return {} end
  local results = {}
  self:_guarded(function()
    -- 1. prepare what is not cached, in one write
    local entries, missing, seen = {}, {}, {}
    for _, item in ipairs(items) do
      local cached = self._cache[item.text]
      if cached then
        entries[item.text] = cached
      elseif not seen[item.text] then
        seen[item.text] = true
        missing[#missing + 1] = item.text
      end
    end
    local failed = {}
    if #missing > 0 then
      local parts = {}
      for _, closing in ipairs(self._to_close) do parts[#parts + 1] = messages.close("S", closing) end
      self._to_close = {}
      local names = {}
      for i, text in ipairs(missing) do
        names[i] = self:_next_name()
        parts[#parts + 1] = messages.parse(names[i], text, {}) .. messages.describe("S", names[i]) .. messages.sync()
      end
      self:_send(table.concat(parts))
      local segments = self:_drain_batch(#missing, function() return { describing = true } end)
      for i, segment in ipairs(segments) do
        if segment.error then
          failed[missing[i]] = self:_server_error(segment.error)
        else
          local fields = segment.fields
          local formats = {}
          if fields then for k, field in ipairs(fields) do formats[k] = codecs.result_format(field.type_oid) end end
          entries[missing[i]] = { name = names[i], oids = segment.parameter_oids or {}, fields = fields, formats = formats }
          self:_remember(missing[i], entries[missing[i]])
        end
      end
    end
    -- 2. bind and execute, one Sync each
    local keep = {}
    for _, entry in pairs(entries) do keep[entry.name] = true end
    local closing, held = {}, {}
    for _, name in ipairs(self._to_close) do
      if keep[name] then held[#held + 1] = name else closing[#closing + 1] = name end
    end
    local parts, sent = {}, {}
    for _, name in ipairs(closing) do parts[#parts + 1] = messages.close("S", name) end
    for index, item in ipairs(items) do
      local entry = entries[item.text]
      if failed[item.text] then
        results[index] = failed[item.text]
      elseif #item.values ~= #entry.oids then
        results[index] = ArgumentError(("postgresql: the statement takes %d parameter(s), %d given"):format(#entry.oids, #item.values))
      else
        local bytes, formats, encoded = {}, {}, true
        for i = 1, #entry.oids do
          local ok, a, b = pcall(codecs.encode, item.values[i], entry.oids[i])
          if not ok then results[index] = a encoded = false break end
          bytes[i], formats[i] = a, b
        end
        if encoded then
          parts[#parts + 1] = messages.bind("", entry.name, formats, bytes, entry.formats) .. messages.execute("", 0) .. messages.sync()
          sent[#sent + 1] = index
        end
      end
    end
    if #parts > 0 then
      self:_send(table.concat(parts))
      self._to_close = held
      local segments = self:_drain_batch(#sent, function(k)
        local entry = entries[items[sent[k]].text]
        if entry.fields then return { current = { fields = entry.fields, formats = entry.formats, rows = {} } } end
        return {}
      end)
      for k, segment in ipairs(segments) do
        local index = sent[k]
        if segment.error then
          results[index] = self:_server_error(segment.error)
        else
          results[index] = last_result(segment)
        end
      end
    end
  end)
  return results
end

Connection.Statement = Statement --[[@as hecate.postgresql.Statement]]
Connection.Pipeline = Pipeline --[[@as hecate.postgresql.Pipeline]]

return core.finalise(Connection)
