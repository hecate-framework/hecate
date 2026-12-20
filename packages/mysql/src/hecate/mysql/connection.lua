-- A session with a MySQL or MariaDB server: transport security and login (connection phase). One exchange at a time. The
-- commands (text and binary protocols) come with the next steps of the roadmap item.
global <const> require, type, error, pcall, tostring

local core = require("hecate.core")
local net = require("hecate.net")
local sql = require("hecate.sql")
local packet = require("hecate.mysql.packet")
local messages = require("hecate.mysql.messages")
local errors = require("hecate.mysql.errors")
local auth = require("hecate.mysql.auth")

local ProtocolViolationError = errors.ProtocolViolationError
local C = messages.CAPABILITY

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
---@overload fun(channel: hecate.mysql.Channel, handshake: hecate.mysql.Handshake, state: { secure: boolean, stream: hecate.net.Stream, capabilities: integer, status: integer }): hecate.mysql.Connection
local Connection = core.class("Connection")

---@param channel hecate.mysql.Channel
---@param handshake hecate.mysql.Handshake
---@param state { secure: boolean, stream: hecate.net.Stream, capabilities: integer, status: integer }
---@private
function Connection:init(channel, handshake, state)
  self._channel, self._handshake, self._closed = channel, handshake, false
  self._secure, self._stream, self._capabilities, self._status = state.secure, state.stream, state.capabilities, state.status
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
  while true do
    local payload = channel:read_packet()
    local kind = messages.kind(payload)
    if kind == "ok" then
      return messages.parse_ok(payload)
    elseif kind == "err" then
      error(errors.from_err(messages.parse_err(payload)), 0)
    elseif kind == "auth_switch" then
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
