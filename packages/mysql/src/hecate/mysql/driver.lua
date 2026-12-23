-- The driver: a factory of connections that implements `hecate.sql.Driver` (data-access.md, "hecate.sql - interfaces"). It
-- turns a URL (`mysql://user:password@host:3306/database?tls=true`, scheme `mysql` or `mariadb`) or a table of options into a
-- stream and a session.
global <const> require, type, error, pairs

local core = require("hecate.core")
local net = require("hecate.net")
local sql = require("hecate.sql")
local Connection = require("hecate.mysql.connection")

local DEFAULT_PORT = 3306

--- What `Driver:connect` accepts besides a URL.
---@class hecate.mysql.ConnectOptions : hecate.mysql.EstablishOptions
---@field host? string
---@field port? integer  3306 by default

--- Options of the driver.
---@class hecate.mysql.DriverOptions
---@field dial? fun(host: string, port: integer): hecate.net.Stream  opens the stream (`net.connect` by default; tests give a scripted stream)

--- The MySQL and MariaDB driver.
---@class hecate.mysql.Driver
---@field private _dial fun(host: string, port: integer): hecate.net.Stream
---@overload fun(options?: hecate.mysql.DriverOptions): hecate.mysql.Driver
local Driver = core.class("Driver", nil, { implements = { sql.Driver } })

---@param options? hecate.mysql.DriverOptions
function Driver:init(options)
  self._dial = options and options.dial or net.connect
end

--- Reads `tls` from the query string of a URL: `true` requires TLS, `prefer` uses it when offered, `false` (or absent) none.
---@param value string|nil
---@return boolean|"prefer"|nil
local function tls_option(value)
  if value == nil or value == "false" then return nil end
  if value == "true" then return true end
  if value == "prefer" then return "prefer" end
  error(core.ArgumentError("mysql: the tls option of a URL is true, prefer or false"), 3)
end

--- Opens a session (*suspends*).
---
--- Raises `hecate.sql.InvalidUrlError` for a malformed URL, `hecate.core.ArgumentError` for a URL of another scheme or a
--- target without user, `hecate.sql.ConnectionError` (or the transport's error) when the server cannot be reached, and
--- `hecate.mysql.AuthenticationError` when the login fails.
---@async
---@param target string|hecate.mysql.ConnectOptions
---@return hecate.mysql.Connection
function Driver:connect(target)
  local options
  if type(target) == "string" then
    local url = sql.parse_url(target)
    if url.scheme ~= "mysql" and url.scheme ~= "mariadb" then
      error(core.ArgumentError("mysql.Driver: the URL scheme is mysql or mariadb, got " .. url.scheme), 2)
    end
    options = { user = url.user, password = url.password, database = url.database, host = url.host, port = url.port,
      tls = tls_option(url.options.tls) }
  elseif type(target) == "table" then
    options = {}
    for key, value in pairs(target) do options[key] = value end
  else
    error(core.ArgumentError("mysql.Driver: connect takes a URL or a table of options"), 2)
  end
  if options.user == nil or options.user == "" then error(core.ArgumentError("mysql.Driver: a user is required"), 2) end
  if options.host == nil then options.host = "localhost" end
  local stream = self._dial(options.host, options.port or DEFAULT_PORT)
  return Connection.establish(stream, options)
end

--- What the driver supports before a session tells the server's version: the `mysql` dialect without `RETURNING`. The
--- descriptor of a connection (`connection:descriptor()`) reports `mariadb` and the real version for a MariaDB server.
---@return { dialect: string, version: string, capabilities: { returning: boolean, savepoints: boolean } }
function Driver:descriptor()
  return { dialect = "mysql", version = "unknown", capabilities = { returning = false, savepoints = true } }
end

return core.finalise(Driver)
