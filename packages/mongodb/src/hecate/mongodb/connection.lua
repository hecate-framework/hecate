-- One connection to a MongoDB server: commands over OP_MSG, one at a time.
global <const> require, type, error, pcall, next, string, utf8

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local bson = require("hecate.mongodb.bson")
local wire = require("hecate.mongodb.internal.wire")
local errors = require("hecate.mongodb.errors")

local ArgumentError, StateError, ProtocolError = core.ArgumentError, core.StateError, core.ProtocolError

-- maxMessageSizeBytes of the server, until it says otherwise
local MAX_MESSAGE_BYTES = 48000000

--- A connection (made by `mongodb.connect`). Concurrent computations may share one: a command holds the connection
--- until its reply is read. A command that is cancelled or fails on the transport or the protocol closes the
--- connection, because the stream can no longer be matched to requests.
---@class hecate.mongodb.Connection
---@overload fun(stream: hecate.net.Stream): hecate.mongodb.Connection
local Connection = core.class("Connection")

--- Wraps a connected `stream`.
--- Complexity: time O(1), space O(1)
---@param stream hecate.net.Stream
function Connection:init(stream)
  self._stream = stream
  self._reader = net.BufferedReader(stream)
  self._lock = reactor.Mutex()
  self._request_id = 0
  self._max_message_bytes = MAX_MESSAGE_BYTES
  self._closed = false
end

--- Whether the connection is closed.
--- Complexity: time O(1), space O(1)
---@return boolean
function Connection:is_closed() return self._closed end

--- Closes the connection (idempotent, never suspends).
--- Complexity: time O(1), space O(1)
function Connection:close()
  if self._closed then return end
  self._closed = true
  self._stream:close()
end

function Connection:__close() self:close() end

--- The reply of the server to the handshake (`maxWireVersion`, `setName`, ...), or nil for a connection that
--- was not made by `mongodb.connect`.
--- Complexity: time O(1), space O(1)
---@return table<string, any>? description
function Connection:server_description() return self._description end

local function refuse(message) error(ArgumentError("mongodb.Connection.command: " .. message), 0) end

-- The encoded command with `$db` added at its end: the command name must stay the first key.
local function body_of(database, command)
  if type(database) ~= "string" or database == "" or database:find("\0", 1, true) or not utf8.len(database) then
    refuse("expected the name of a database")
  end
  if type(command) ~= "table" or next(command) == nil then refuse("expected a command, a table that is not empty") end
  if next(command, next(command)) ~= nil and not bson._has_order(command) then
    refuse("a command of several keys needs their order, as its name comes first: build it with bson.document")
  end
  if command["$db"] ~= nil then refuse("$db is set from the database argument") end
  local encoded = bson.encode(command)
  local element = "\2$db\0" .. string.pack("<s4", database .. "\0")
  return string.pack("<i4", #encoded + #element) .. encoded:sub(5, -2) .. element .. "\0",
    encoded:match("^[^%z]*", 6)
end

--- Runs a command on `database` and returns the reply of the server (*suspends*). A command of several keys is made
--- with `bson.document`, its name first.
---
--- Raises `hecate.mongodb.CommandError` when the server refuses the command, `hecate.core.ArgumentError` for
--- arguments that cannot be sent, `hecate.core.StateError` on a closed connection, `hecate.core.ProtocolError` for a
--- reply that does not follow the protocol, and the errors of the transport.
--- Complexity: time O(n log n + m), space O(n + m)
--- n size of the command
--- m bytes of the reply
---@async
---@param database string
---@param command table<string, any>
---@return table<string, any> reply
function Connection:command(database, command)
  local body, name = body_of(database, command)
  return self:_exchange(body, name)
end

-- A command whose `documents`, already encoded and concatenated, travel in a section of their own, named
-- `identifier`: they count against the size of the message, not against that of the command.
---@async
function Connection:_command(database, command, identifier, documents)
  local body, name = body_of(database, command)
  local section = string.pack("<i4z", 4 + #identifier + 1 + #documents, identifier) .. documents
  return self:_exchange(body, name, section)
end

---@async
function Connection:_exchange(body, name, sequence)
  if self._closed then error(StateError("mongodb: the connection is closed"), 0) end
  local permit <close> = self._lock:lock()
  if self._closed then error(StateError("mongodb: the connection is closed"), 0) end
  local request_id = self._request_id % 0x7fffffff + 1
  self._request_id = request_id
  local ok, result = pcall(function()
    self._stream:write(wire.request(request_id, body, sequence))
    local reply = bson.decode(wire.read_reply(self._reader, request_id, self._max_message_bytes))
    if type(reply.ok) ~= "number" then error(ProtocolError("mongodb: a reply without its `ok` field"), 0) end
    return reply
  end)
  if not ok then
    self:close()
    error(result, 0)
  end
  if result.ok ~= 1 then
    local text = type(result.errmsg) == "string" and result.errmsg or "the server refused the command"
    error(errors.CommandError({ message = "mongodb: " .. text,
      context = { code = result.code, code_name = result.codeName, command = name } }), 0)
  end
  return result
end

--- Sends `hello` and keeps the reply (used by `mongodb.connect`).
---@async
function Connection:_greet()
  local description = self:command("admin", { hello = 1 })
  local size = description.maxMessageSizeBytes
  if type(size) == "number" and size > 0 and size < MAX_MESSAGE_BYTES then self._max_message_bytes = size // 1 end
  self._description = description
end

core.finalise(Connection)

return Connection
