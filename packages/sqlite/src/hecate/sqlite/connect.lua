-- `sqlite.connect`: the options of a connection, from a URL or a table, validated before anything is opened.
global <const> require, type, error, pcall, pairs, ipairs, tostring, tonumber, math

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local sql = require("hecate.sql")
local Connection = require("hecate.sqlite.connection")
local errors = require("hecate.sqlite.errors")

local ArgumentError = core.ArgumentError

--- Options of `sqlite.connect`.
---@class hecate.sqlite.ConnectOptions
---@field path? string  file path or `:memory:` (default); a `file:` URI is accepted
---@field readonly? boolean  open without write access, never create (default false)
---@field busy_timeout? integer  milliseconds to wait for a lock (default 5000)
---@field max_rows? integer  most rows one call may receive (default: unbounded); beyond it the call fails and the connection stays usable
---@field statement_cache_size? integer  statements kept prepared per connection (default 100, 0: none)
---@field foreign_keys? boolean  enforce foreign keys (default true; SQLite's own default is off)
---@field journal_mode? string  for a file database, e.g. `wal` (default `wal`; ignored for `:memory:` and a read-only database)
---@field inline? boolean  run a short read on the calling thread (default true; `false`: every call goes to the worker thread, for a file database on a slow disk and for tests)
---@field connect_timeout? number  seconds allowed to open the database (default 10)
---@field logger? hecate.log.Logger  receives the records of the statements (default: `log.default()`)
---@field instrumentation? hecate.sql.Instrumentation|false  measures and logs each statement (`sql.query` at debug severity, parameters never logged); default: one logging through `logger`; `false`: none
---@field native? table  the module to use instead of `hecate.sqlite.native` (tests)

local ALLOWED = {
  path = true, readonly = true, busy_timeout = true, max_rows = true, statement_cache_size = true, foreign_keys = true,
  journal_mode = true, connect_timeout = true, native = true, inline = true,
  logger = true, instrumentation = true,
}
--- The longest `busy_timeout`, in milliseconds (a 32-bit integer in SQLite).
local MAX_BUSY_TIMEOUT = 2147483647
local JOURNAL_MODES = { delete = true, truncate = true, persist = true, memory = true, wal = true, off = true }

--- Seconds allowed to open a database when `connect_timeout` is not given.
local CONNECT_TIMEOUT = 10

local function bad(message) error(ArgumentError("sqlite.connect: " .. message), 0) end

local function boolean(name, value)
  if value == "true" or value == "1" then return true end
  if value == "false" or value == "0" then return false end
  bad(name .. " of a URL is true or false")
end

local function integer(name, value)
  local number = value:match("^%d+$") and math.tointeger(tonumber(value))
  if not number then bad(name .. " of a URL must be an integer") end
  return number
end

--- Reads `sqlite:///path/to.db?readonly=true&...` or `sqlite://:memory:` (or `:memory:`) into options.
---
--- Raises `hecate.sql.InvalidUrlError` for a malformed URL and `hecate.core.ArgumentError` for another scheme or an
--- unknown query option.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@param url string
---@return hecate.sqlite.ConnectOptions
local function parse_url(url)
  if url == ":memory:" then return { path = ":memory:" } end
  local parsed = sql.parse_url(url)
  if parsed.scheme ~= "sqlite" then bad("the URL scheme must be sqlite") end
  ---@type table<string, any>
  local options = { path = parsed.database or ":memory:" }
  for key, value in pairs(parsed.options) do
    if key == "readonly" or key == "foreign_keys" then
      options[key] = boolean(key, value)
    elseif key == "busy_timeout" or key == "statement_cache_size" or key == "max_rows" then
      options[key] = integer(key, value)
    elseif key == "journal_mode" then
      options.journal_mode = value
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
  if options.path ~= nil and type(options.path) ~= "string" then bad("path must be a string") end
  for _, key in ipairs({ "readonly", "foreign_keys", "inline" }) do
    if options[key] ~= nil and type(options[key]) ~= "boolean" then bad(key .. " must be a boolean") end
  end
  for _, key in ipairs({ "busy_timeout", "statement_cache_size" }) do
    local value = options[key]
    if value ~= nil and (math.type(value) ~= "integer" or value < 0) then bad(key .. " must be a non-negative integer") end
  end
  if options.busy_timeout ~= nil and options.busy_timeout > MAX_BUSY_TIMEOUT then
    bad("busy_timeout must not exceed " .. MAX_BUSY_TIMEOUT .. " milliseconds")
  end
  if options.max_rows ~= nil and (math.type(options.max_rows) ~= "integer" or options.max_rows < 1) then
    bad("max_rows must be a positive integer")
  end
  if options.journal_mode ~= nil and not (type(options.journal_mode) == "string" and JOURNAL_MODES[options.journal_mode:lower()]) then
    bad("journal_mode must be delete, truncate, persist, memory, wal or off")
  end
  if options.connect_timeout ~= nil and (type(options.connect_timeout) ~= "number" or options.connect_timeout <= 0) then
    bad("connect_timeout must be a positive number")
  end
end

-- What the native module builds values with (`native/README.md`).
local constructors = { null = sql.NULL }

--- The configuration of the native module for validated `options`.
---@param options table
---@return table
local function configuration(options)
  local file = options.path ~= ":memory:" and not options.readonly
  return { path = options.path, readonly = options.readonly, busy_timeout = options.busy_timeout,
    foreign_keys = options.foreign_keys, inline = options.inline, statement_cache_size = options.statement_cache_size, max_rows = options.max_rows,
    journal_mode = file and (options.journal_mode or "wal") or nil }
end

--- Opens a connection with the native module. The module wakes the reactor through a loopback TCP connection to a listener
--- opened here (`native/README.md`). Any other peer of the listener is closed.
---@async
---@param native table
---@param options table
---@return hecate.sqlite.Connection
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
      error(sql.ConnectionError({ message = "sqlite: the connection was lost", context = { reason = "closed" } }), 0)
    end
    local info, failure = handle:take()
    if info == nil then error(errors.of(failure), 0) end
    return Connection(handle, completion, info, options.instrumentation or nil)
  end)
  if not ok then
    handle:close()
    if completion then completion:close() end
    error(result, 0)
  end
  return result
end

--- Opens a database (*suspends*) and returns the connection. `target` is a URL or an options table; `overrides` replace
--- options of the URL.
---
--- Raises `hecate.sql.ConnectionError` when the database cannot be opened, `hecate.core.ArgumentError` for a bad option
--- (nothing is opened).
--- Complexity: time O(n), space O(n)
--- n length of the target and number of options
---@async
---@param target string|hecate.sqlite.ConnectOptions
---@param overrides? hecate.sqlite.ConnectOptions
---@param defaults? hecate.sqlite.ConnectOptions  options used when neither the target nor `overrides` gives them
---@return hecate.sqlite.Connection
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
  options.path = options.path or ":memory:"
  local native = options.native or core.require_native("hecate.sqlite.native")
  return reactor.deadline(options.connect_timeout or CONNECT_TIMEOUT, open, native, options)
end

return { connect = connect, parse_url = parse_url }
