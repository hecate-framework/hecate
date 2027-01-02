-- The client: a pool of connections to one server, and its databases.
global <const> require, type, error, math, utf8, pairs

local core = require("hecate.core")
local Collection = require("hecate.mongodb.collection")
local dial = require("hecate.mongodb.internal.dial")
local Pool = require("hecate.mongodb.internal.pool")

--- A database of a client (made by `client:database(name)`).
---@class hecate.mongodb.Database
---@field name string
---@overload fun(client: hecate.mongodb.Client, name: string): hecate.mongodb.Database
local Database = core.class("Database")

--- Complexity: time O(1), space O(1)
---@param client hecate.mongodb.Client
---@param name string
function Database:init(client, name)
  self._client = client
  self.name = name
end

local function check_name(where, name)
  if type(name) ~= "string" or name == "" or name:find("\0", 1, true) or not utf8.len(name) then
    error(core.ArgumentError(where .. ": expected a name, a string of UTF-8 that is not empty"), 0)
  end
end

--- A collection of the database.
---
--- Raises `hecate.core.ArgumentError` for a name that is not a non-empty string.
--- Complexity: time O(n), space O(1)
--- n length of the name
---@param name string
---@return hecate.mongodb.Collection
function Database:collection(name)
  check_name("mongodb.Database.collection", name)
  return Collection(self, name)
end

--- Runs a database command on a connection of the pool and returns its reply (*suspends*), as
--- `connection:command` does.
---
--- Raises what `connection:command` raises, `hecate.mongodb.PoolTimeoutError` and, on a closed client,
--- `hecate.core.StateError`.
--- Complexity: time O(n log n + m), space O(n + m)
--- n size of the command
--- m bytes of the reply
---@async
---@param command table<string, any>
---@return table<string, any> reply
function Database:command(command)
  return self._client._pool:with(function(connection) return connection:command(self.name, command) end)
end

-- A command with its documents, already encoded, in a section of their own.
---@async
function Database:_send(command, identifier, documents)
  return self._client._pool:with(function(connection)
    return connection:_command(self.name, command, identifier, documents)
  end)
end

-- The reply to `hello` of one of the connections.
---@async
function Database:_description()
  return self._client._pool:with(function(connection) return connection:server_description() or {} end)
end

core.finalise(Database)

--- Options of `mongodb.Client`: those of `mongodb.connect`, and of the pool.
---@class hecate.mongodb.ClientOptions : hecate.mongodb.ConnectOptions
---@field max_size? integer  most connections (default 10)
---@field acquire_timeout? number  seconds an operation waits for a free connection (default 30)

local POOL_OPTIONS = { max_size = true, acquire_timeout = true }

--- A client of one server, safe to share between computations: each operation takes a connection of its bounded pool.
--- Connections are opened when first needed and reused; an operation is not retried.
---@class hecate.mongodb.Client
---@overload fun(options?: hecate.mongodb.ClientOptions): hecate.mongodb.Client
local Client = core.class("Client")

--- Creates a client; nothing is connected yet.
---
--- Raises `hecate.core.ArgumentError` for an unknown option or a value out of range.
--- Complexity: time O(n), space O(n)
--- n number of options
---@param options? hecate.mongodb.ClientOptions
function Client:init(options)
  if options == nil then options = {} end
  dial.check("mongodb.Client", options, POOL_OPTIONS)
  local max_size, timeout = options.max_size or 10, options.acquire_timeout or 30
  if math.type(max_size) ~= "integer" or max_size < 1 then
    error(core.ArgumentError("mongodb.Client: max_size must be a positive integer"), 0)
  end
  if type(timeout) ~= "number" or not (timeout > 0) then
    error(core.ArgumentError("mongodb.Client: acquire_timeout must be a positive number"), 0)
  end
  local address = {}
  for key, value in pairs(options) do
    if not POOL_OPTIONS[key] then address[key] = value end
  end
  self._pool = Pool(function() return dial.open(address) end, max_size, timeout)
end

--- A database of the server.
---
--- Raises `hecate.core.ArgumentError` for a name that is not a non-empty string.
--- Complexity: time O(n), space O(1)
--- n length of the name
---@param name string
---@return hecate.mongodb.Database
function Client:database(name)
  check_name("mongodb.Client.database", name)
  return Database(self, name)
end

--- Closes the client (idempotent, never suspends): later operations raise `hecate.core.StateError`. Cursors still
--- open are left to expire on the server.
--- Complexity: time O(k), space O(1)
--- k number of idle connections
function Client:close() self._pool:close() end

function Client:__close() self:close() end

return core.finalise(Client)
