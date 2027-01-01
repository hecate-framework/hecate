-- `mysql.connect`: the options of a connection, from a URL or a table, validated before anything is opened.
global <const> require, type, error, pcall, pairs, ipairs, tostring, tonumber, math

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local sql = require("hecate.sql")
local Connection = require("hecate.mysql.connection")
local errors = require("hecate.mysql.errors")

local ArgumentError = core.ArgumentError

--- Options of `mysql.connect`.
---@class hecate.mysql.ConnectOptions
---@field host? string  default `localhost`; a path starting with `/` is a Unix-domain socket
---@field port? integer  default 3306
---@field user string  required
---@field password? string
---@field database? string
---@field tls? boolean|"prefer"|table  `true`: TLS required and the certificate and name verified (the default for a host that is not local); `"prefer"`: TLS when the server offers it, not verified, for `localhost` and the loopback addresses only (their default); `false`: never (the default for a Unix-domain socket); a table: required and verified, with `ca_pem` (an authority trusted **in addition to** the system's, OQ-197), `cert_pem`, `key_pem`, `server_name`
---@field connect_timeout? number  seconds allowed for the TCP connection, TLS and login (default 10)
---@field statement_cache_size? integer  most prepared statements kept per session (default 100)
---@field max_rows? integer  most rows one call may receive (default: unbounded); beyond it the connection fails with a protocol error
---@field logger? hecate.log.Logger  receives the records of the statements (default: `log.default()`)
---@field instrumentation? hecate.sql.Instrumentation|false  measures and logs each statement (`sql.query` at debug severity, parameters never logged); default: one logging through `logger`; `false`: none
---@field native? table  the module to use instead of `hecate.mysql.native` (tests)

local ALLOWED = {
  host = true, port = true, user = true, password = true, database = true, tls = true, connect_timeout = true,
  statement_cache_size = true, max_rows = true, native = true, logger = true, instrumentation = true,
}
local TLS_KEYS = { ca_pem = true, cert_pem = true, key_pem = true, server_name = true }
local URL_TLS = { ["true"] = true, ["false"] = false, prefer = "prefer" }

--- Seconds allowed to open a session when `connect_timeout` is not given.
local CONNECT_TIMEOUT = 10

local function bad(message) error(ArgumentError("mysql.connect: " .. message), 0) end

-- Whether the host is this machine by name or by a loopback address (127.0.0.0/8, ::1).
local function is_local(host)
  local name = host:lower()
  return name == "localhost" or name == "::1" or name == "[::1]" or name:match("^127%.%d+%.%d+%.%d+$") ~= nil
end

--- Reads `mysql://user:password@host:port/database?tls=...&connect_timeout=...` (or `mariadb://`) into options.
---
--- Raises `hecate.sql.InvalidUrlError` for a malformed URL and `hecate.core.ArgumentError` for another scheme or an
--- unknown query option.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@param url string
---@return hecate.mysql.ConnectOptions
local function parse_url(url)
  local parsed = sql.parse_url(url)
  if parsed.scheme ~= "mysql" and parsed.scheme ~= "mariadb" then bad("the URL scheme must be mysql or mariadb") end
  local options = { host = parsed.host, port = parsed.port, user = parsed.user, password = parsed.password, database = parsed.database }
  for key, value in pairs(parsed.options) do
    if key == "tls" then
      if URL_TLS[value] == nil then bad("the tls option of a URL is true, prefer or false") end
      options.tls = URL_TLS[value]
    elseif key == "connect_timeout" then
      local seconds = value:match("^%d+%.?%d*$") and tonumber(value)
      if not seconds or seconds == math.huge then bad("connect_timeout must be a finite decimal number") end
      options.connect_timeout = seconds
    else
      bad(("unknown URL option %q"):format(key))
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
  for _, key in ipairs({ "host", "password", "database" }) do
    if options[key] ~= nil and type(options[key]) ~= "string" then bad(key .. " must be a string") end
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
  if type(tls) == "table" and tls.ca_pem and not tls.ca_pem:find("-----BEGIN CERTIFICATE-----", 1, true) then
    bad("tls.ca_pem holds no certificate")
  end
  if options.connect_timeout ~= nil and (type(options.connect_timeout) ~= "number" or options.connect_timeout <= 0) then
    bad("connect_timeout must be a positive number")
  end
  for _, key in ipairs({ "statement_cache_size", "max_rows" }) do
    local value = options[key]
    if value ~= nil and (math.type(value) ~= "integer" or value < 1) then bad(key .. " must be a positive integer") end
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
}

--- The configuration of the native module for validated `options`.
---@param options table
---@return table
local function configuration(options)
  local tls = options.tls
  local given = type(tls) == "table" and tls or {}
  return { host = options.host, port = options.port, user = options.user, password = options.password,
    database = options.database,
    tls = (tls == false and "disable") or (tls == "prefer" and "prefer") or "require",
    ca_pem = given.ca_pem, cert_pem = given.cert_pem, key_pem = given.key_pem, server_name = given.server_name,
    statement_cache_size = options.statement_cache_size or 100, max_rows = options.max_rows }
end

--- Opens a session with the native module. The module wakes the reactor through a loopback TCP connection to a listener
--- opened here (`native/README.md`). Any other peer of the listener is closed.
---@async
---@param native table
---@param options table
---@return hecate.mysql.Connection
local function open(native, options)
  local listener <close> = net.listen("127.0.0.1", 0, { family = "inet" })
  local handle = native.open(configuration(options), listener:local_address().port, constructors)
  local completion
  local ok, result = pcall(function()
    local expected = handle:port()
    while not completion do
      local stream = listener:accept()
      if stream:peer_address().port == expected then completion = stream else stream:close() end
    end
    listener:close()
    if completion:read(1) == nil then
      error(sql.ConnectionError({ message = "mysql: the connection was lost", context = { reason = "closed" } }), 0)
    end
    local info, failure = handle:take()
    if info == nil then error(errors.of(failure, options), 0) end
    return Connection(handle, completion, info, options.instrumentation or nil)
  end)
  if not ok then
    handle:close()
    if completion then completion:close() end
    error(result, 0)
  end
  return result
end

--- Connects, negotiates TLS, logs in and returns the session (*suspends*). `target` is a URL or an options table;
--- `overrides` replace options of the URL.
---
--- Raises `hecate.sql.ConnectionError` when the server cannot be reached or refuses the session,
--- `hecate.mysql.AuthenticationError` (a `ConnectionError`) when the login fails, `hecate.core.ArgumentError` for a
--- bad option (nothing is opened).
--- Complexity: time O(n), space O(n)
--- n total size of the target and the options
---@async
---@param target string|hecate.mysql.ConnectOptions
---@param overrides? hecate.mysql.ConnectOptions
---@param defaults? hecate.mysql.ConnectOptions  options used when neither the target nor `overrides` gives them
---@return hecate.mysql.Connection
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
  options.port = options.port or 3306
  if options.tls == nil then
    if unix then options.tls = false
    elseif is_local(options.host) then options.tls = "prefer"
    else options.tls = true end
  end
  if unix and options.tls then bad("a Unix-domain socket cannot use TLS") end
  if options.tls == "prefer" and not is_local(options.host) then
    bad("tls = \"prefer\" does not verify the certificate: it is for local hosts only, use tls = true")
  end
  local native = options.native or core.require_native("hecate.mysql.native")
  return reactor.deadline(options.connect_timeout or CONNECT_TIMEOUT, open, native, options)
end

return { connect = connect, parse_url = parse_url }
