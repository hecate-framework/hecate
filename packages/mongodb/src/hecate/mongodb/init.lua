-- Public entry point of hecate.mongodb.
global <const> require

local errors = require("hecate.mongodb.errors")
local Connection = require("hecate.mongodb.connection")
local Client = require("hecate.mongodb.client")
local dial = require("hecate.mongodb.internal.dial")

--- The MongoDB driver: the client, connections and the BSON codec. Authentication is not written yet.
---@class hecate.mongodb
---@field version string  the version of the package
---@field bson hecate.mongodb.bson  the BSON codec and its values
local mongodb = {
  version = "0.1.0",
}

mongodb.bson = require("hecate.mongodb.bson")
mongodb.Connection = Connection
mongodb.Client = Client
mongodb.CommandError = errors.CommandError
mongodb.PoolTimeoutError = errors.PoolTimeoutError

--- Options of `mongodb.connect`.
---@class hecate.mongodb.ConnectOptions
---@field host? string  default `127.0.0.1`
---@field port? integer  default 27017
---@field tls? boolean|hecate.net.TlsClientOptions  `true` or the options of `net.connect_tls` (verification is always on)
---@field nodelay? boolean
---@field keepalive? boolean

--- Connects and greets the server with `hello` (*suspends*). There is no authentication yet: the server must
--- accept unauthenticated connections.
--- Complexity: time O(n), space O(n)
--- n bytes of the reply to the handshake
---@async
---@param options? hecate.mongodb.ConnectOptions
---@return hecate.mongodb.Connection connection
function mongodb.connect(options)
  if options == nil then options = {} end
  dial.check("mongodb.connect", options)
  return dial.open(options)
end

return mongodb
