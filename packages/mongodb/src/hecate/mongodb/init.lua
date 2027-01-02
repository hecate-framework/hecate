-- Public entry point of hecate.mongodb.
global <const> require, type, error, pairs, pcall, math, tostring

local core = require("hecate.core")
local net = require("hecate.net")
local errors = require("hecate.mongodb.errors")
local Connection = require("hecate.mongodb.connection")

--- The MongoDB driver: the BSON codec and connections. Authentication is not written yet.
---@class hecate.mongodb
---@field version string  the version of the package
---@field bson hecate.mongodb.bson  the BSON codec and its values
local mongodb = {
  version = "0.1.0",
}

mongodb.bson = require("hecate.mongodb.bson")
mongodb.Connection = Connection
mongodb.CommandError = errors.CommandError

--- Options of `mongodb.connect`.
---@class hecate.mongodb.ConnectOptions
---@field host? string  default `127.0.0.1`
---@field port? integer  default 27017
---@field tls? boolean|hecate.net.TlsClientOptions  `true` or the options of `net.connect_tls` (verification is always on)
---@field nodelay? boolean
---@field keepalive? boolean

local ALLOWED = { host = true, port = true, tls = true, nodelay = true, keepalive = true }

local function bad(message) error(core.ArgumentError("mongodb.connect: " .. message), 0) end

local function validate(options)
  if type(options) ~= "table" then bad("expects an options table") end
  for key in pairs(options) do
    if not ALLOWED[key] then bad("unknown option " .. tostring(key)) end
  end
  if options.host ~= nil and type(options.host) ~= "string" then bad("host must be a string") end
  local port = options.port
  if port ~= nil and (math.type(port) ~= "integer" or port < 1 or port > 65535) then bad("port must be 1..65535") end
  if options.tls ~= nil and type(options.tls) ~= "boolean" and type(options.tls) ~= "table" then
    bad("tls must be a boolean or a table")
  end
  for _, key in pairs({ "nodelay", "keepalive" }) do
    if options[key] ~= nil and type(options[key]) ~= "boolean" then bad(key .. " must be a boolean") end
  end
end

--- Connects and greets the server with `hello` (*suspends*). There is no authentication yet: the server must
--- accept unauthenticated connections.
--- Complexity: time O(n), space O(n)
--- n bytes of the reply to the handshake
---@async
---@param options? hecate.mongodb.ConnectOptions
---@return hecate.mongodb.Connection connection
function mongodb.connect(options)
  if options == nil then options = {} end
  validate(options)
  local host, port = options.host or "127.0.0.1", options.port or 27017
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
  local connection = Connection(stream)
  local ok, err = pcall(connection._greet, connection)
  if not ok then
    connection:close()
    error(err, 0)
  end
  return connection
end

return mongodb
