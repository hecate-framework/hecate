-- A session with a MySQL or MariaDB server: transport security and login (connection phase), then the commands of the text
-- protocol (`COM_QUERY`, `COM_PING`, `COM_RESET_CONNECTION`, `COM_QUIT`). One exchange at a time. The binary protocol (prepared
-- statements) comes with the next step of the roadmap item.
global <const> require, type, error, pcall, tostring, tonumber, table, next, ipairs

local core = require("hecate.core")
local net = require("hecate.net")
local sql = require("hecate.sql")
local packet = require("hecate.mysql.packet")
local messages = require("hecate.mysql.messages")
local errors = require("hecate.mysql.errors")
local auth = require("hecate.mysql.auth")
local text = require("hecate.mysql.text")
local binary = require("hecate.mysql.binary")
local Statement = require("hecate.mysql.statement")

local ProtocolViolationError = errors.ProtocolViolationError
local C = messages.CAPABILITY
local transactions = require("hecate.sql.transaction")

-- A server that asks again and again to switch authentication would hold the login forever: a login needs one switch at most.
local MAX_AUTH_SWITCHES = 4

local ISOLATION = {
  ["read uncommitted"] = "READ UNCOMMITTED", ["read committed"] = "READ COMMITTED",
  ["repeatable read"] = "REPEATABLE READ", serializable = "SERIALIZABLE",
}

--- Options of `Connection.establish`.
---@class hecate.mysql.EstablishOptions
---@field user string
---@field password? string  absent means an empty password
---@field database? string
---@field host? string  the TLS server name by default
---@field tls? boolean|"prefer"|table  `true` or a table (`ca_pem`, `system_roots`, `cert_pem`, `key_pem`, `server_name`, `tls_config`, `handshake_timeout`) requires TLS; `"prefer"` uses it when the server offers it
---@field tls_upgrade? fun(stream: hecate.net.Stream): hecate.net.Stream  replaces the TLS handshake (tests)
---@field max_packet_size? integer

--- A session. Prefer `mysql.connect` (later step) or `Connection.establish` for a stream of your own.
---@class hecate.mysql.Connection
---@field private _channel hecate.mysql.Channel
---@field private _closed boolean
---@field private _secure boolean
---@field private _handshake hecate.mysql.Handshake
---@field private _stream hecate.net.Stream
---@field private _capabilities integer
---@field private _status integer
---@field private _busy boolean
---@overload fun(channel: hecate.mysql.Channel, handshake: hecate.mysql.Handshake, state: { secure: boolean, stream: hecate.net.Stream, capabilities: integer, status: integer }): hecate.mysql.Connection
local Connection = core.class("Connection", nil, { implements = { sql.Connection } })

---@param channel hecate.mysql.Channel
---@param handshake hecate.mysql.Handshake
---@param state { secure: boolean, stream: hecate.net.Stream, capabilities: integer, status: integer }
---@private
function Connection:init(channel, handshake, state)
  self._channel, self._handshake, self._closed = channel, handshake, false
  self._secure, self._stream, self._capabilities, self._status = state.secure, state.stream, state.capabilities, state.status
  self._busy = false
end

--- The server version, as the server announces it (without the MariaDB `5.5.5-` prefix).
---@return string
function Connection:server_version() return self._handshake.server_version end

--- Whether the server is MariaDB.
---@return boolean
function Connection:is_mariadb() return self._handshake.is_mariadb end

--- The id of the connection on the server (`KILL`).
---@return integer
function Connection:connection_id() return self._handshake.connection_id end

--- Whether the connection is encrypted with TLS.
---@return boolean
function Connection:is_secure() return self._secure end

--- The capability flags both sides agreed on.
---@return integer
function Connection:capabilities() return self._capabilities end

--- The server status flags of the last OK packet.
---@return integer
function Connection:status() return self._status end

---@return boolean
function Connection:is_closed() return self._closed end

--- Closes the connection (idempotent, never suspends), without a goodbye. Use `quit` to say goodbye.
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._stream:close()
end

--- Sends `COM_QUIT` and closes the connection (*suspends*). Failures are ignored.
---@async
function Connection:quit()
  if self._closed then return end
  pcall(function()
    self._channel:reset_sequence()
    self._channel:write_packet(messages.quit())
  end)
  self:close()
end

--- Runs one exchange: raises `StateError` on a closed connection or while another exchange is in progress. When the exchange
--- fails with anything but an `ERR_Packet` of the server (a lost stream, a protocol violation, a cancellation), the stream is
--- out of step with the server and the connection is closed; an `ERR_Packet` leaves it usable.
---@async
---@private
---@param fn fun(channel: hecate.mysql.Channel): any, any?
---@return any, any?
function Connection:_exchange(fn)
  if self._closed then error(core.StateError("mysql.Connection: the connection is closed"), 3) end
  if self._busy then error(core.StateError("mysql.Connection: another exchange is in progress on this connection"), 3) end
  self._busy = true
  self._channel:reset_sequence()
  local packed = table.pack(pcall(fn, self._channel))
  self._busy = false
  if not packed[1] then
    local failure = packed[2]
    local server = type(failure) == "table" and type(failure.context) == "table" and failure.context.native_code ~= nil
    if not server then self:close() end
    error(failure, 0)
  end
  return packed[2], packed[3]
end

--- Sends a statement with the text protocol (`COM_QUERY`) and returns its result (*suspends*). The statement is sent as it is:
--- bound parameters need the binary protocol (prepared statements, a later step), and a statement is never built by
--- interpolating values, so a non-empty `parameters` raises `StateError`.
---
--- Raises the `hecate.sql` error that stands for the server's error (`hecate.mysql.errors.from_err`).
---@async
---@param statement string|hecate.query.Node  a statement, or an expression tree translated for the dialect of the server
---@param parameters? any[]
---@return hecate.sql.ResultSet
function Connection:execute(statement, parameters)
  if sql.dialect.is_expression(statement) then return sql.dialect.run(self, statement --[[@as hecate.query.Node]], "execute") end
  if type(statement) ~= "string" then error(core.ArgumentError("mysql.Connection: a statement is a string or an expression"), 2) end
  if parameters ~= nil and next(parameters) ~= nil then
    local prepared = self:prepare(statement)
    local ok, result = pcall(prepared.execute, prepared, parameters)
    prepared:close()
    if not ok then error(result, 0) end
    return result
  end
  local result, status = self:_exchange(function(channel)
    channel:write_packet(messages.query(statement))
    return text.read_results(channel)
  end)
  self._status = status
  return result
end

--- The same as `execute`: a statement that returns rows. Both return a `hecate.sql.ResultSet`.
---@async
---@param statement string|hecate.query.Node
---@param parameters? any[]
---@return hecate.sql.ResultSet
function Connection:query(statement, parameters) return self:execute(statement, parameters) end

--- Prepares a statement (`COM_STMT_PREPARE`, *suspends*). The statement uses the uniform placeholders of `hecate.sql` (`$1`,
--- `:name`), which become the `?` of MySQL; its parameters travel in the binary protocol, never interpolated in the text.
---@async
---@param statement string
---@return hecate.mysql.Statement
function Connection:prepare(statement)
  if type(statement) ~= "string" then error(core.ArgumentError("mysql.Connection: a statement is a string"), 2) end
  local translated, order = sql.translate_placeholders(statement, "question")
  local info = self:_exchange(function(channel)
    channel:write_packet(binary.prepare(translated))
    local first = channel:read_packet()
    if first:byte(1) == 0xff then error(errors.from_err(messages.parse_err(first)), 0) end
    local ok = binary.parse_prepare_ok(first)
    local function skip(count)
      if count == 0 then return end
      for _ = 1, count do messages.parse_column_definition(channel:read_packet()) end
      local eof = channel:read_packet()
      if eof:byte(1) ~= 0xfe then error(ProtocolViolationError({ message = "mysql: definitions are not followed by EOF",
        context = { reason = "unexpected_packet" } }), 0) end
    end
    skip(ok.parameters)
    skip(ok.columns)
    return ok
  end)
  return Statement(self, info.id, order, info.parameters, info.columns)
end

--- Runs `fn(tx)` in a transaction (`hecate.sql.transaction`): a savepoint inside one. MySQL has no `BEGIN ISOLATION LEVEL`: the
--- isolation level and the access mode of an outermost transaction are set with `SET TRANSACTION` just before it.
---@async
---@param fn fun(tx: hecate.sql.TransactionHandle): any
---@param options? hecate.sql.TransactionOptions
---@return any
function Connection:transaction(fn, options)
  if options and transactions.depth(self) == 0 and (options.isolation or options.read_only) then
    local modes = {}
    if options.isolation then
      local level = ISOLATION[options.isolation]
      if not level then error(core.ArgumentError(("mysql.Connection: unknown isolation level %q"):format(tostring(options.isolation))), 2) end
      modes[1] = "ISOLATION LEVEL " .. level
    end
    if options.read_only then modes[#modes + 1] = "READ ONLY" end
    self:execute("SET TRANSACTION " .. table.concat(modes, ", "))
    options = {}
  end
  return transactions.transaction(self, fn, options)
end

--- What the driver reports about this server: `{ dialect, version, capabilities }`. The dialect is `mariadb` or `mysql` (the
--- translator of `hecate.sql` follows it); `RETURNING` is a capability of MariaDB 10.5 and later.
---@return { dialect: string, version: string, capabilities: { returning: boolean, savepoints: boolean } }
function Connection:descriptor()
  local version = self._handshake.server_version
  local major, minor = version:match("^(%d+)%.(%d+)")
  local returning = false
  if self._handshake.is_mariadb and major then
    returning = tonumber(major) > 10 or (tonumber(major) == 10 and tonumber(minor) >= 5)
  end
  return { dialect = self._handshake.is_mariadb and "mariadb" or "mysql", version = version,
    capabilities = { returning = returning, savepoints = true } }
end

--- Checks that the server answers (`COM_PING`, *suspends*). Gives `false`, and closes the connection when the exchange failed or
--- the connection is closed.
---@async
---@return boolean
function Connection:ping()
  if self._closed then return false end
  local ok = pcall(self._exchange, self, function(channel)
    channel:write_packet(messages.ping())
    local payload = channel:read_packet()
    if payload:byte(1) == 0xff then error(errors.from_err(messages.parse_err(payload)), 0) end
    self._status = messages.parse_ok(payload).status
  end)
  return ok
end

--- Restores the session as a new connection (`COM_RESET_CONNECTION`: the transaction in progress, user variables, temporary
--- tables), which the pool calls when it takes the connection back (*suspends*). A transaction left open is rolled back first.
---@async
function Connection:reset()
  if transactions.depth(self) > 0 then self:execute("ROLLBACK") end
  self:_exchange(function(channel)
    channel:write_packet(messages.reset_connection())
    local payload = channel:read_packet()
    if payload:byte(1) == 0xff then error(errors.from_err(messages.parse_err(payload)), 0) end
    self._status = messages.parse_ok(payload).status
  end)
end

--- Runs a prepared statement of this connection (*suspends*); used by `Statement`.
---@async
---@param id integer
---@param values any[]
---@return hecate.sql.ResultSet
function Connection:_run_statement(id, values)
  local result, status = self:_exchange(function(channel)
    channel:write_packet(binary.execute(id, values))
    return text.read_results(channel, true)
  end)
  self._status = status
  return result
end

--- Sends `COM_STMT_CLOSE` (no answer); used by `Statement`.
---@async
---@param id integer
function Connection:_close_statement(id)
  if self._closed or self._busy then return end
  pcall(function()
    self._channel:reset_sequence()
    self._channel:write_packet(binary.close(id))
  end)
end

function Connection:__close() self:close() end

--- Negotiates TLS (MySQL Internals, "SSL Request"): sends the `SSLRequest` packet, runs the TLS handshake, and continues on
--- the encrypted stream (the sequence ids go on). Returns the stream and whether it is encrypted.
---@async
---@param channel hecate.mysql.Channel
---@param stream hecate.net.Stream
---@param handshake hecate.mysql.Handshake
---@param options hecate.mysql.EstablishOptions
---@param capabilities integer  the flags of the response, which the `SSLRequest` repeats
---@return hecate.net.Stream
---@return boolean secure
local function negotiate_tls(channel, stream, handshake, options, capabilities)
  local mode = options.tls
  if mode == false or mode == nil then return stream, false end
  if handshake.capabilities & C.SSL == 0 then
    if mode == "prefer" then return stream, false end
    error(sql.ConnectionError({ message = "mysql: the server does not support TLS, which was required",
      context = { reason = "tls_unsupported" } }), 0)
  end
  channel:write_packet(messages.ssl_request(capabilities, messages.CHARSET_UTF8MB4))
  local upgraded
  if options.tls_upgrade then
    upgraded = options.tls_upgrade(stream)
  else
    local given = type(mode) == "table" and mode or {}
    local config = given.tls_config or net.tls.client_config({ ca_pem = given.ca_pem, system_roots = given.system_roots,
      cert_pem = given.cert_pem, key_pem = given.key_pem })
    local name = given.server_name or options.host
    if name == nil then error(core.ArgumentError("mysql: tls needs host or tls.server_name (the name the certificate is verified against)"), 0) end
    upgraded = net.tls.connect(stream, name, config, { handshake_timeout = given.handshake_timeout })
  end
  channel:set_stream(upgraded)
  return upgraded, true
end

--- Runs the authentication exchange after the handshake response until the server answers OK (MySQL Internals,
--- "Authentication Method Mismatch", `caching_sha2_password` fast and full authentication).
---@async
---@param channel hecate.mysql.Channel
---@param options hecate.mysql.EstablishOptions
---@param secure boolean
---@return hecate.mysql.OkPacket
local function authenticate(channel, options, secure)
  local password = options.password or ""
  local switches = 0
  while true do
    local payload = channel:read_packet()
    local kind = messages.kind(payload)
    if kind == "ok" then
      return messages.parse_ok(payload)
    elseif kind == "err" then
      error(errors.from_err(messages.parse_err(payload)), 0)
    elseif kind == "auth_switch" then
      switches = switches + 1
      if switches > MAX_AUTH_SWITCHES then
        error(ProtocolViolationError({ message = "mysql: the server keeps asking for another authentication",
          context = { reason = "unexpected_packet" } }), 0)
      end
      local plugin, data = messages.parse_auth_switch(payload)
      if plugin ~= auth.CACHING_SHA2 then error(auth.unsupported(plugin), 0) end
      channel:write_packet(auth.scramble(password, data))
    elseif kind == "auth_more_data" then
      local status = payload:sub(2)
      if status == auth.FAST_AUTH_SUCCESS then
        -- the OK packet follows
      elseif status == auth.PERFORM_FULL_AUTH then
        if not secure then error(auth.rsa_unsupported(), 0) end
        channel:write_packet(password .. "\0")
      else
        error(ProtocolViolationError({ message = "mysql: unexpected AuthMoreData", context = { reason = "unexpected_packet" } }), 0)
      end
    else
      error(ProtocolViolationError({ message = "mysql: unexpected packet during authentication",
        context = { reason = "unexpected_packet" } }), 0)
    end
  end
end

--- Opens a session on `stream`, which it owns from now on (closed when anything fails): reads the server's handshake,
--- negotiates TLS when `options.tls` asks for it, and logs in with `caching_sha2_password` (*suspends*).
---@async
---@param stream hecate.net.Stream
---@param options hecate.mysql.EstablishOptions
---@return hecate.mysql.Connection
function Connection.establish(stream, options)
  local ok, result = pcall(function()
    local channel = packet.Channel(stream, { max_packet_size = options.max_packet_size })
    local first = channel:read_packet()
    if messages.kind(first) == "err" then error(errors.from_err(messages.parse_err(first)), 0) end
    local handshake = messages.parse_handshake(first)
    local capabilities = messages.BASE_CAPABILITIES & handshake.capabilities
    if options.database then capabilities = capabilities | C.CONNECT_WITH_DB end
    if options.tls and options.tls ~= false and handshake.capabilities & C.SSL ~= 0 then capabilities = capabilities | C.SSL end
    local settings = { user = options.user, password = options.password, database = options.database, host = options.host,
      tls = options.tls, tls_upgrade = options.tls_upgrade }
    local current, secure = negotiate_tls(channel, stream, handshake, settings, capabilities)
    stream = current
    channel:write_packet(messages.handshake_response({ capabilities = capabilities, charset = messages.CHARSET_UTF8MB4,
      user = options.user, auth_response = auth.scramble(options.password or "", handshake.nonce),
      database = options.database, plugin = auth.CACHING_SHA2 }))
    local done = authenticate(channel, settings, secure)
    channel:read_ahead()
    channel:reset_sequence()
    return Connection(channel, handshake, { secure = secure, stream = current, capabilities = capabilities, status = done.status })
  end)
  if not ok then
    stream:close()
    error(result, 0)
  end
  return result
end

return core.finalise(Connection)
