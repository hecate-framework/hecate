-- `postgresql.connect`: the options of a connection, from a URL or a table, validated before anything is opened.
global <const> require, type, error, pcall, pairs, ipairs, tostring, tonumber, math, string

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local sql = require("hecate.sql")
local Connection = require("hecate.postgresql.connection")

local ArgumentError = core.ArgumentError

--- Options of `postgresql.connect`.
---@class hecate.postgresql.ConnectOptions
---@field host? string  default `localhost`; a path starting with `/` is the directory of a Unix-domain socket
---@field port? integer  default 5432
---@field user string  required
---@field password? string
---@field database? string  default: the user's (the server's rule)
---@field tls? boolean|"prefer"|table  `true`: TLS required and the certificate verified (it cannot be disabled, ADR 0024; the default for a host that is not local); `"prefer"`: TLS when the server offers it, plain otherwise (the default for `localhost` and the loopback addresses); `false`: never (the default for a Unix-domain socket); a table: required, with `ca_pem`, `system_roots`, `cert_pem`, `key_pem`, `server_name`, `tls_config`, `handshake_timeout` of `net.tls`
---@field application_name? string
---@field parameters? table<string, string>  further run-time parameters for the startup message
---@field connect_timeout? number  seconds allowed for the TCP connection, TLS and login (default 10)
---@field on_notice? fun(notice: hecate.postgresql.Notice)  called for each `NoticeResponse` (safe fields only)
---@field on_notification? fun(notification: hecate.postgresql.Notification)  called for each `NOTIFY` that arrives; without it they are queued for `next_notification`
---@field max_queued_notifications? integer  default 1024
---@field max_message_size? integer  largest backend message body accepted (default 1 GiB - 1)
---@field statement_cache_size? integer  most prepared statements kept per session (default 256)
---@field statement_cache_bytes? integer  most memory the cached statements may take on the client, estimated (default 5 MiB)
---@field allow_cleartext_auth? boolean  allow a password sent in clear text on an unencrypted connection (default false: refused)
---@field max_rows? integer  most rows one call may receive in total (default: unbounded); beyond it the connection fails with a protocol error
---@field max_scram_iterations? integer  most iterations a SCRAM server may ask for (default 100000)
---@field logger? hecate.log.Logger  receives the warnings of the driver (default: `log.default()`)
---@field nodelay? boolean
---@field keepalive? boolean
---@field stream? hecate.net.Stream  a connected stream to use instead of opening one (tests, tunnels)

local ALLOWED = {
  host = true, port = true, user = true, password = true, database = true, tls = true, application_name = true,
  parameters = true, connect_timeout = true, on_notice = true, on_notification = true, max_queued_notifications = true,
  max_message_size = true, statement_cache_size = true, statement_cache_bytes = true, allow_cleartext_auth = true, max_scram_iterations = true, max_rows = true,
  nodelay = true, keepalive = true, stream = true, logger = true,
}

--- Seconds allowed to open a session when `connect_timeout` is not given.
local CONNECT_TIMEOUT = 10

-- Whether the host is this machine by name or by a loopback address (127.0.0.0/8, ::1).
local function is_local(host)
  local name = host:lower()
  return name == "localhost" or name == "::1" or name == "[::1]" or name:match("^127%.%d+%.%d+%.%d+$") ~= nil
end

local function bad(message) error(ArgumentError("postgresql.connect: " .. message), 0) end

local SSLMODES = { disable = false, allow = "prefer", prefer = "prefer", require = true, ["verify-ca"] = true, ["verify-full"] = true }
local URL_OPTIONS = { sslmode = true, application_name = true, connect_timeout = true }

--- Reads `postgresql://user:password@host:port/database?sslmode=...&application_name=...&connect_timeout=...` into options.
--- The `sslmode` values `require`, `verify-ca` and `verify-full` all mean TLS with the certificate verified; `allow` maps to
--- `prefer` (TLS when the server offers it, plain otherwise: this driver never starts in plain text and then upgrades).
---
--- Raises `hecate.sql.InvalidUrlError` for a malformed URL and `hecate.core.ArgumentError` for an unknown query option.
---@param url string
---@return hecate.postgresql.ConnectOptions
local function parse_url(url)
  local parsed = sql.parse_url(url)
  if parsed.scheme ~= "postgresql" and parsed.scheme ~= "postgres" then
    bad("the URL scheme must be postgresql or postgres")
  end
  local options = { host = parsed.host, port = parsed.port, user = parsed.user, password = parsed.password, database = parsed.database }
  for key, value in pairs(parsed.options) do
    if not URL_OPTIONS[key] then bad(("unknown URL option %q"):format(key)) end
    if key == "sslmode" then
      local mode = SSLMODES[value]
      if mode == nil then bad(("unknown sslmode %q"):format(value)) end
      options.tls = mode
    elseif key == "connect_timeout" then
      -- a finite decimal only: `tonumber` would also accept hexadecimal, `nan` and `inf`
      local seconds = value:match("^%d+%.?%d*$") and tonumber(value)
      if not seconds or seconds ~= seconds or seconds == math.huge then bad("connect_timeout must be a finite decimal number") end
      options.connect_timeout = seconds
    else
      options[key] = value
    end
  end
  return options
end

local function validate(options)
  for key in pairs(options) do
    if not ALLOWED[key] then bad(("unknown option %q"):format(tostring(key))) end
  end
  if type(options.user) ~= "string" or options.user == "" then bad("user is required") end
  if options.port ~= nil and (math.type(options.port) ~= "integer" or options.port < 1 or options.port > 65535) then bad("port must be 1..65535") end
  for _, key in ipairs({ "host", "password", "database", "application_name" }) do
    if options[key] ~= nil and type(options[key]) ~= "string" then bad(key .. " must be a string") end
  end
  local tls = options.tls
  if tls ~= nil and tls ~= true and tls ~= false and tls ~= "prefer" and type(tls) ~= "table" then
    bad("tls must be a boolean, \"prefer\" or a table")
  end
  if options.connect_timeout ~= nil and (type(options.connect_timeout) ~= "number" or options.connect_timeout <= 0) then
    bad("connect_timeout must be a positive number")
  end
  for _, key in ipairs({ "max_queued_notifications", "max_message_size", "statement_cache_size", "statement_cache_bytes", "max_scram_iterations", "max_rows" }) do
    local value = options[key]
    if value ~= nil and (math.type(value) ~= "integer" or value < 1) then bad(key .. " must be a positive integer") end
  end
  for _, key in ipairs({ "on_notice", "on_notification" }) do
    if options[key] ~= nil and type(options[key]) ~= "function" then bad(key .. " must be a function") end
  end
  if options.parameters ~= nil then
    if type(options.parameters) ~= "table" then bad("parameters must be a table") end
    for name, value in pairs(options.parameters) do
      if type(name) ~= "string" or type(value) ~= "string" then bad("parameters holds strings") end
    end
  end
end

--- Connects, negotiates TLS, logs in and returns the session (*suspends*). `target` is a URL or an options table; `overrides`
--- replace options of the URL.
---
--- Raises `hecate.sql.ConnectionError` when the server cannot be reached or refuses the session,
--- `hecate.postgresql.AuthenticationError` (a `ConnectionError`) when the login fails, `hecate.core.ArgumentError` for a
--- bad option (nothing is opened).
---@async
---@param target string|hecate.postgresql.ConnectOptions
---@param overrides? hecate.postgresql.ConnectOptions
---@param defaults? hecate.postgresql.ConnectOptions  options used when neither the target nor `overrides` gives them
---@return hecate.postgresql.Connection
local function connect(target, overrides, defaults)
  local options = {}
  for key, value in pairs(defaults or {}) do options[key] = value end
  local given
  if type(target) == "string" then
    given = parse_url(target)
  elseif type(target) == "table" then
    given = target
  else
    bad("expects a URL or an options table")
  end
  for key, value in pairs(given) do options[key] = value end
  for key, value in pairs(overrides or {}) do options[key] = value end
  validate(options)
  local unix = options.host ~= nil and options.host:sub(1, 1) == "/"
  options.host = options.host or "localhost"
  options.port = options.port or 5432
  if options.tls == nil then
    if unix or options.stream then options.tls = false
    elseif is_local(options.host) then options.tls = "prefer"
    else options.tls = true end
  end
  if unix and options.tls then bad("a Unix-domain socket cannot use TLS") end

  --- Opens a transport stream to the server (also used by `Connection:cancel`, which needs a second one).
  local function opener()
    local ok, result
    if unix then
      ok, result = pcall(net.connect_pipe, options.host .. "/.s.PGSQL." .. options.port)
    else
      ok, result = pcall(net.connect, options.host, options.port, { nodelay = options.nodelay, keepalive = options.keepalive })
    end
    if not ok then
      if core.is_instance_of(result, core.NetworkError) then
        error(sql.ConnectionError({ message = ("postgresql: cannot connect to %s:%d"):format(options.host, options.port),
          cause = result, context = { reason = "unreachable", host = options.host, port = options.port } }), 0)
      end
      error(result, 0)
    end
    return result
  end
  if not options.stream then options.opener = opener end
  local function open()
    return Connection.establish(options.stream or opener(), options)
  end
  return reactor.deadline(options.connect_timeout or CONNECT_TIMEOUT, open)
end

return { connect = connect, parse_url = parse_url }
