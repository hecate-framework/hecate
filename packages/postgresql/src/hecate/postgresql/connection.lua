-- A session with a PostgreSQL server: transport security, startup, authentication, and (further down) the
-- query protocols. One exchange at a time: each request holds the connection until the server's `ReadyForQuery`, so
-- the replies always match the requests. A failure of the transport, a cancellation or a violation of the protocol
-- closes the connection, because the stream can no longer be matched to requests; a server error does not (the exchange
-- is drained to `ReadyForQuery` first).
global <const> require, type, error, pcall, ipairs, pairs, table, string, tostring, math, next, select

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local sql = require("hecate.sql")
local messages = require("hecate.postgresql.messages")
local errors = require("hecate.postgresql.errors")
local scram = require("hecate.postgresql.scram")

local AuthenticationError = errors.AuthenticationError
local ProtocolViolationError = errors.ProtocolViolationError
local AUTH = messages.AUTH

--- The transaction status the server reports with each `ReadyForQuery`.
---@alias hecate.postgresql.TransactionStatus "idle"|"transaction"|"failed"
local STATUS = { I = "idle", T = "transaction", E = "failed" }

--- A session. Concurrent computations may share one: each exchange holds it until its replies are read.
---@class hecate.postgresql.Connection
---@field private _stream hecate.net.Stream
---@field private _reader hecate.net.BufferedReader
---@field private _lock hecate.reactor.Mutex
---@field private _closed boolean
---@field private _parameters table<string, string>
---@field private _status string  the last `ReadyForQuery` status byte
---@overload fun(stream: hecate.net.Stream, options: table): hecate.postgresql.Connection
local Connection = core.class("Connection")

--- Wraps an established stream. Prefer `postgresql.connect`, or `Connection.establish` for a stream of your own.
---@param stream hecate.net.Stream
---@param options table
---@private
function Connection:init(stream, options)
  self._stream = stream
  self._options = options
  self._reader = net.BufferedReader(stream)
  self._lock = reactor.Mutex()
  self._closed = false
  self._parameters = {}
  self._status = "I"
  self._max_message = options.max_message_size
  self._on_notice = options.on_notice
  self._on_notification = options.on_notification
  self._notifications = {}
  self._secure = options.secure == true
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
  local notification = { pid = message.pid, channel = message.channel, payload = message.payload }
  if self._on_notification then
    self._on_notification(notification)
  else
    local queue = self._notifications
    if #queue >= (self._options.max_queued_notifications or 1024) then table.remove(queue, 1) end
    queue[#queue + 1] = notification
  end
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
  while true do
    local tag, message = self:_read()
    if tag == "R" then
      self:_authenticate(message)
    elseif tag == "K" then
      self._pid, self._secret = message.pid, message.secret
    elseif tag == "Z" then
      self._status = message.status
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
      max_message_size = options.max_message_size, on_notice = options.on_notice,
      on_notification = options.on_notification, host = options.host, port = options.port, tls = options.tls,
      max_queued_notifications = options.max_queued_notifications })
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

--- Closes the connection (idempotent, never suspends), without a goodbye: the server ends a session whose client vanished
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

function Connection:__close() self:close() end

return core.finalise(Connection)
