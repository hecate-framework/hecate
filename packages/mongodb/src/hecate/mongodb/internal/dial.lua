-- Options of a server address, shared by `mongodb.connect` and `mongodb.Client`, and the opening of a connection.
global <const> require, type, error, pairs, pcall, math, tostring

local core = require("hecate.core")
local net = require("hecate.net")
local Connection = require("hecate.mongodb.connection")

---@class hecate.mongodb.internal.dial
local dial = {}

local ADDRESS = { host = true, port = true, tls = true, nodelay = true, keepalive = true }

--- Raises `hecate.core.ArgumentError` unless `options` is a table holding a server address and the keys of `others`.
--- Complexity: time O(n), space O(1)
--- n number of options
---@param where string  the function named in the message
---@param options any
---@param others? table<string, boolean>
function dial.check(where, options, others)
  local function bad(message) error(core.ArgumentError(where .. ": " .. message), 0) end
  if type(options) ~= "table" then bad("expects an options table") end
  for key in pairs(options) do
    if not ADDRESS[key] and not (others and others[key]) then bad("unknown option " .. tostring(key)) end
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

--- A new connection to the server of `options` (already checked), greeted with `hello` (*suspends*).
--- Complexity: time O(n), space O(n)
--- n bytes of the reply to the handshake
---@async
---@param options hecate.mongodb.ConnectOptions
---@return hecate.mongodb.Connection
function dial.open(options)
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

return dial
