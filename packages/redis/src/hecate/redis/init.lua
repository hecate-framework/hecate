-- hecate.redis: a client for Redis and compatible servers (Valkey, KeyDB), RESP3 with a RESP2 fallback.
global <const> require, type, error, pcall, tostring, tonumber, string, pairs, ipairs, math

local core = require("hecate.core")
local net = require("hecate.net")
local resp = require("hecate.redis.resp")
local errors = require("hecate.redis.errors")
local Connection = require("hecate.redis.connection")

local ArgumentError = core.ArgumentError

--- The Redis client.
---@class hecate.redis
---@field version string  the version of this package, the version of Hecate (`VERSION`, ADR 0005)
---@field null hecate.redis.Null  the null of an aggregate reply
---@field RedisError hecate.redis.RedisError
---@field TransactionAbortedError hecate.redis.TransactionAbortedError
---@field Connection hecate.redis.Connection
local redis = {
  version = "0.2.0rc1",
  null = resp.null,
  RedisError = errors.RedisError,
  TransactionAbortedError = errors.TransactionAbortedError,
  Connection = Connection,
  resp = resp,
}

--- Options of `redis.connect`.
---@class hecate.redis.ConnectOptions
---@field host? string  default `127.0.0.1`
---@field port? integer  default 6379
---@field username? string  ACL user
---@field password? string
---@field database? integer  `SELECT` after connecting
---@field tls? boolean|hecate.net.TlsClientOptions  `true` or the options of `net.connect_tls` (verification is always on)
---@field protocol? integer  2 or 3 (default 3, falling back to 2 when the server refuses `HELLO 3`)
---@field client_name? string  `CLIENT SETNAME`
---@field nodelay? boolean
---@field keepalive? boolean
---@field on_push? fun(push: hecate.redis.Push)  called for RESP3 push messages that arrive between replies
---@field allow_cleartext_auth? boolean  allow a password on a plain TCP connection to a host that is not the local machine (default false: refused)
---@field limits? { depth?: integer, elements?: integer, string_bytes?: integer }  bounds on one reply

local ALLOWED = {
  host = true, port = true, username = true, password = true, database = true, tls = true, protocol = true,
  client_name = true, nodelay = true, keepalive = true, on_push = true, limits = true, allow_cleartext_auth = true,
}

local LIMITS = { depth = true, elements = true, string_bytes = true }

local function bad(message) error(ArgumentError("redis.connect: " .. message), 0) end

local function percent_decode(text) return (text:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end

--- Parses `redis://[user[:password]@]host[:port][/database]` (`rediss://` for TLS) into options.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@param url string
---@return hecate.redis.ConnectOptions
function redis.parse_url(url)
  if type(url) ~= "string" then bad("the URL must be a string") end
  local scheme, rest = url:match("^(rediss?)://(.*)$")
  if not scheme then bad("the URL must start with redis:// or rediss://") end
  local options = { tls = scheme == "rediss" or nil }
  local authority, path = rest:match("^([^/]*)/?(.*)$")
  local userinfo, hostport = authority:match("^(.*)@(.*)$")
  if not userinfo then hostport = authority end
  if userinfo then
    local user, password = userinfo:match("^([^:]*):(.*)$")
    if user then
      if user ~= "" then options.username = percent_decode(user) end
      options.password = percent_decode(password)
    else
      options.password = percent_decode(userinfo)
    end
  end
  local host, port = hostport:match("^%[(.-)%]:?(%d*)$")
  -- two patterns, not `:?(%d*)`: that one backtracks in quadratic time
  if not host then host, port = hostport:match("^([^:]*):(%d*)$") end
  if not host then host, port = hostport:match("^[^:]*$"), "" end
  if host == nil then bad("invalid host in the URL") end
  if host ~= "" then options.host = host end
  if port ~= "" then options.port = tonumber(port) end
  if path ~= "" then
    local database = path:match("^(%d+)$")
    if not database then bad("the path of the URL must be a database number") end
    options.database = tonumber(database)
  end
  return options
end

local function validate(options)
  for key in pairs(options) do
    if not ALLOWED[key] then bad(("unknown option %q"):format(tostring(key))) end
  end
  if options.port ~= nil and (math.type(options.port) ~= "integer" or options.port < 1 or options.port > 65535) then bad("port must be 1..65535") end
  if options.protocol ~= nil and options.protocol ~= 2 and options.protocol ~= 3 then bad("protocol must be 2 or 3") end
  if options.database ~= nil and (math.type(options.database) ~= "integer" or options.database < 0) then bad("database must be a non-negative integer") end
  for _, key in ipairs({ "host", "username", "password", "client_name" }) do
    if options[key] ~= nil and type(options[key]) ~= "string" then bad(key .. " must be a string") end
  end
  if options.password ~= nil and options.username ~= nil and options.password == "" then bad("an empty password with a user") end
  if options.tls ~= nil and type(options.tls) ~= "boolean" and type(options.tls) ~= "table" then bad("tls must be a boolean or a table") end
  if options.on_push ~= nil and type(options.on_push) ~= "function" then bad("on_push must be a function") end
  for _, key in ipairs({ "nodelay", "keepalive", "allow_cleartext_auth" }) do
    if options[key] ~= nil and type(options[key]) ~= "boolean" then bad(key .. " must be a boolean") end
  end
  if options.limits ~= nil then
    if type(options.limits) ~= "table" then bad("limits must be a table") end
    for key, value in pairs(options.limits) do
      if not LIMITS[key] then bad(("unknown limit %q"):format(tostring(key))) end
      if math.type(value) ~= "integer" or value < 1 then bad("the limit " .. key .. " must be a positive integer") end
    end
  end
  if options.username ~= nil and options.password == nil then bad("a user needs a password") end
  if options.password ~= nil and not options.tls and not options.allow_cleartext_auth then
    local host = options.host or "127.0.0.1"
    if not (host == "localhost" or host == "::1" or host:match("^127%.%d+%.%d+%.%d+$")) then
      bad("a password would travel in clear text to " .. host .. ": use tls, or set allow_cleartext_auth = true")
    end
  end
end

--- Connects, authenticates and selects the database (*suspends*). `target` is a URL or an options table.
--- The server error of a refused login is raised as `RedisError` (`context.kind` `WRONGPASS`, `NOAUTH`, ...), and the
--- connection is closed.
--- Complexity: time O(n), space O(n)
--- n bytes of the URL and of the strings of the options
---@async
---@param target string|hecate.redis.ConnectOptions
---@param overrides? hecate.redis.ConnectOptions  options that replace those of the target
---@return hecate.redis.Connection connection
function redis.connect(target, overrides)
  local options = {}
  if type(target) == "string" then
    options = redis.parse_url(target)
  elseif type(target) == "table" then
    for key, value in pairs(target) do options[key] = value end
  else
    bad("expects a URL or an options table")
  end
  if overrides ~= nil and type(overrides) ~= "table" then bad("the overrides must be a table") end
  for key, value in pairs(overrides or {}) do options[key] = value end
  validate(options)
  local host, port = options.host or "127.0.0.1", options.port or 6379
  local transport = { nodelay = options.nodelay, keepalive = options.keepalive }
  local stream
  if options.tls then
    local tls = {}
    local given = options.tls
    if type(given) == "table" then for k, v in pairs(given) do tls[k] = v end end
    for k, v in pairs(transport) do tls[k] = v end
    stream = net.connect_tls(host, port, tls)
  else
    stream = net.connect(host, port, transport)
  end
  local connection = Connection(stream, { protocol = 2, on_push = options.on_push, limits = options.limits })
  local ok, err = pcall(function()
    local wanted = options.protocol or 3
    local hello = { "HELLO", "3" }
    if options.password ~= nil then
      hello[#hello + 1] = "AUTH"
      hello[#hello + 1] = options.username or "default"
      hello[#hello + 1] = options.password
    end
    if options.client_name then hello[#hello + 1] = "SETNAME" hello[#hello + 1] = options.client_name end
    if wanted == 3 then
      local fine, result = pcall(connection.call, connection, hello)
      if fine then
        connection._protocol = 3
      elseif core.is_instance_of(result, errors.RedisError) and (result.context.kind == "ERR" or result.context.kind == "NOPROTO") and result.message:find("unknown command", 1, true) or
        core.is_instance_of(result, errors.RedisError) and result.context.kind == "NOPROTO" then
        wanted = 2 -- a server without HELLO or RESP3: fall back
      else
        error(result, 0)
      end
    end
    if wanted == 2 then
      if options.password ~= nil then
        if options.username then connection:command("AUTH", options.username, options.password)
        else connection:command("AUTH", options.password) end
      end
      if options.client_name then connection:command("CLIENT", "SETNAME", options.client_name) end
    end
    if options.database and options.database ~= 0 then connection:command("SELECT", options.database) end
  end)
  if not ok then
    connection:close()
    local refusal = err --[[@as hecate.redis.RedisError]]
    if core.is_instance_of(err, errors.RedisError) then
      -- the text of a refusal may echo the arguments of the login (the password): keep the kind only
      error(errors.RedisError({ message = "redis: the server refused the connection setup (" .. refusal.context.kind .. ")",
        context = { kind = refusal.context.kind, command = refusal.context.command } }), 0)
    end
    error(err, 0)
  end
  return connection
end

return redis
