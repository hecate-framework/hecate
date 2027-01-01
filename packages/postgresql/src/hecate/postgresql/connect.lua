-- `postgresql.connect`: the options of a connection, from a URL or a table, validated before anything is opened.
global <const> require, type, error, pcall, pairs, ipairs, tostring, tonumber, math, string, utf8

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local sql = require("hecate.sql")
local Connection = require("hecate.postgresql.connection")
local errors = require("hecate.postgresql.errors")

local ArgumentError = core.ArgumentError

--- Options of `postgresql.connect`.
---@class hecate.postgresql.ConnectOptions
---@field host? string  default `localhost`; a path starting with `/` is the directory of a Unix-domain socket
---@field port? integer  default 5432
---@field user string  required
---@field password? string
---@field database? string  default: the user's (the server's rule)
---@field tls? boolean|"prefer"|table  `true`: TLS required and the certificate verified (it cannot be disabled, ADR 0024; the default for a host that is not local); `"prefer"`: TLS when the server offers it, plain otherwise (the default for `localhost` and the loopback addresses); `false`: never (the default for a Unix-domain socket); a table: required, with `ca_pem` (the authorities to trust instead of the system's), `cert_pem`, `key_pem`, `server_name`
---@field application_name? string
---@field parameters? table<string, string>  further run-time parameters of the session
---@field connect_timeout? number  seconds allowed for the TCP connection, TLS and login (default 10)
---@field on_notice? fun(notice: hecate.postgresql.Notice)  called for each notice of the server (safe fields only); it cannot use its own connection (a `StateError`)
---@field on_notification? fun(notification: hecate.postgresql.Notification)  called for each `NOTIFY` that arrives; without it they are queued for `next_notification`. It cannot use its own connection (a `StateError`)
---@field max_queued_notifications? integer  default 1024
---@field statement_cache_size? integer  most prepared statements kept per session (default 256)
---@field statement_cache_bytes? integer  most memory the cached statements may take on the client (default 5 MiB)
---@field allow_cleartext_auth? boolean  send the password in clear text when the server asks for it on a connection that is not encrypted (default false: the login is refused)
---@field max_rows? integer  most rows one call may receive (default: unbounded); beyond it the connection fails with a protocol error
---@field logger? hecate.log.Logger  receives the warnings of the driver and the records of its statements (default: `log.default()`)
---@field instrumentation? hecate.sql.Instrumentation|false  measures and logs each statement (`sql.query` at debug severity, parameters never logged); default: one logging through `logger`; `false`: none
---@field native? table  the module to use instead of `hecate.postgresql.native` (tests)

local ALLOWED = {
  host = true, port = true, user = true, password = true, database = true, tls = true, application_name = true,
  parameters = true, connect_timeout = true, on_notice = true, on_notification = true, max_queued_notifications = true,
  statement_cache_size = true, statement_cache_bytes = true, max_rows = true, logger = true, native = true,
  allow_cleartext_auth = true, instrumentation = true,
}

--- Seconds allowed to open a session when `connect_timeout` is not given.
local CONNECT_TIMEOUT = 10

-- Whether the host is this machine by name or by a loopback address (127.0.0.0/8, ::1).
local function is_local(host)
  local name = host:lower()
  return name == "localhost" or name == "::1" or name == "[::1]" or name:match("^127%.%d+%.%d+%.%d+$") ~= nil
end

local function bad(message) error(ArgumentError("postgresql.connect: " .. message), 0) end

local TLS_KEYS = { ca_pem = true, cert_pem = true, key_pem = true, server_name = true }

local SSLMODES = { disable = false, allow = "prefer", prefer = "prefer", require = true, ["verify-ca"] = true, ["verify-full"] = true }
local URL_OPTIONS = { sslmode = true, application_name = true, connect_timeout = true }

--- Reads `postgresql://user:password@host:port/database?sslmode=...&application_name=...&connect_timeout=...` into options.
--- The `sslmode` values `require`, `verify-ca` and `verify-full` all mean TLS with the certificate verified; `allow` maps to
--- `prefer` (TLS when the server offers it, plain otherwise: this driver never starts in plain text and then upgrades).
---
--- Raises `hecate.sql.InvalidUrlError` for a malformed URL and `hecate.core.ArgumentError` for an unknown query option.
--- Complexity: time O(n), space O(n)
--- n length of the URL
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
      -- the value is not repeated (OQ-111)
      if mode == nil then bad("unknown sslmode (disable, allow, prefer, require, verify-ca or verify-full)") end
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
  for _, key in ipairs({ "host", "user", "database", "application_name" }) do
    if options[key] and not utf8.len(options[key]) then bad(key .. " must be UTF-8") end
  end
  local tls = options.tls
  if tls ~= nil and tls ~= true and tls ~= false and tls ~= "prefer" and type(tls) ~= "table" then
    bad("tls must be a boolean, \"prefer\" or a table")
  end
  if type(tls) == "table" then
    for key, value in pairs(tls) do
      if not TLS_KEYS[key] then bad(("unknown tls option %q"):format(tostring(key))) end
      if type(value) ~= "string" then bad("tls." .. key .. " must be a string") end
    end
  end
  if options.connect_timeout ~= nil and (type(options.connect_timeout) ~= "number" or options.connect_timeout <= 0) then
    bad("connect_timeout must be a positive number")
  end
  for _, key in ipairs({ "max_queued_notifications", "statement_cache_size", "statement_cache_bytes", "max_rows" }) do
    local value = options[key]
    if value ~= nil and (math.type(value) ~= "integer" or value < 1) then bad(key .. " must be a positive integer") end
  end
  if options.allow_cleartext_auth ~= nil and type(options.allow_cleartext_auth) ~= "boolean" then
    bad("allow_cleartext_auth must be a boolean")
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

-- What the native module builds values with (`native/README.md`).
local constructors = {
  null = sql.NULL,
  date = function(year, month, day) return sql.Date(year, month, day) end,
  timestamp = function(year, month, day, hour, minute, second, offset)
    return sql.Timestamp(sql.Date(year, month, day), hour, minute, second, offset)
  end,
  decimal = function(text) return sql.Decimal(text) end,
  uuid = function(text) return sql.Uuid(text) end,
}

--- The configuration of the native module for validated `options`.
---@param options table
---@return table
local function configuration(options)
  local tls = options.tls
  local given = type(tls) == "table" and tls or {}
  -- UTF-8 text, ISO dates and standard-conforming strings are what the module and the translators of `hecate.sql` rely on.
  local parameters = { DateStyle = "ISO, MDY", standard_conforming_strings = "on" }
  for name, value in pairs(options.parameters or {}) do parameters[name] = value end
  return { host = options.host, port = options.port, user = options.user, password = options.password,
    database = options.database, application_name = options.application_name, options = parameters,
    tls = (tls == false and "disable") or (tls == "prefer" and "prefer") or "require",
    ca_pem = given.ca_pem, cert_pem = given.cert_pem, key_pem = given.key_pem, server_name = given.server_name,
    statement_cache_size = options.statement_cache_size or 256,
    statement_cache_bytes = options.statement_cache_bytes or 5 * 1024 * 1024,
    max_rows = options.max_rows, allow_cleartext_auth = options.allow_cleartext_auth }
end

--- Opens a session with the native module. The module wakes the reactor through two loopback TCP connections to a
--- listener opened here (`native/README.md`, "Waking the reactor"): one for the completions, one for the events. Any
--- other peer of the listener is closed.
---@async
---@param native table
---@param options table
---@return hecate.postgresql.Connection
local function open(native, options)
  local listener <close> = net.listen("127.0.0.1", 0, { family = "inet" })
  local handle = native.open(configuration(options), listener:local_address().port, constructors)
  local completion, wake
  local ok, result = pcall(function()
    local completion_port, event_port = handle:ports()
    while not (completion and wake) do
      local stream = listener:accept()
      local port = stream:peer_address().port
      if port == completion_port and not completion then completion = stream
      elseif port == event_port and not wake then wake = stream
      else stream:close() end
    end
    listener:close()
    if completion:read(1) == nil then
      error(sql.ConnectionError({ message = "postgresql: the connection was lost", context = { reason = "closed" } }), 0)
    end
    local info, failure = handle:take()
    if info == nil then
      -- A stock local server offers TLS with a self-signed certificate, which `prefer` refuses: say the way out (OQ-201).
      if failure.kind == "tls" and failure.reason ~= "tls_unsupported" and options.tls == "prefer"
          and is_local(options.host) then
        failure.message = (failure.message or "TLS failed")
          .. " (for a local server without a trusted certificate, use sslmode=disable)"
      end
      error(errors.of(failure, options), 0)
    end
    return Connection(handle, completion, wake, info, options)
  end)
  if not ok then
    handle:close()
    if completion then completion:close() end
    if wake then wake:close() end
    error(result, 0)
  end
  return result
end

--- Connects, negotiates TLS, logs in and returns the session (*suspends*). `target` is a URL or an options table;
--- `overrides` replace options of the URL.
---
--- Raises `hecate.sql.ConnectionError` when the server cannot be reached or refuses the session,
--- `hecate.postgresql.AuthenticationError` (a `ConnectionError`) when the login fails, `hecate.core.ArgumentError` for a
--- bad option (nothing is opened).
--- Complexity: time O(n), space O(n)
--- n size of the target and the options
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
  options.instrumentation = sql.Instrumentation.of_connection(options.instrumentation, options.logger) or false
  local unix = options.host ~= nil and options.host:sub(1, 1) == "/"
  options.host = options.host or "localhost"
  options.port = options.port or 5432
  if options.tls == nil then
    if unix then options.tls = false
    elseif is_local(options.host) then options.tls = "prefer"
    else options.tls = true end
  end
  if unix and options.tls then bad("a Unix-domain socket cannot use TLS") end
  local native = options.native or core.require_native("hecate.postgresql.native")
  return reactor.deadline(options.connect_timeout or CONNECT_TIMEOUT, open, native, options)
end

return { connect = connect, parse_url = parse_url }
