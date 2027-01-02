-- A server cursor: the batches of a `find` or `aggregate`, read one `getMore` at a time.
global <const> require, type, error, pcall

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local bson = require("hecate.mongodb.bson")

-- the most a `killCursors` may delay the end of a scope
local KILL_SECONDS = 5

--- The results of `find` and `aggregate`. One computation reads a cursor at a time. A cursor that is not read to its
--- end holds resources on the server until it is closed: declare it `<close>`, or iterate with `documents()`.
---@class hecate.mongodb.Cursor
---@overload fun(database: hecate.mongodb.Database, reply: table, batch_size?: integer): hecate.mongodb.Cursor
local Cursor = core.class("Cursor")

-- The identifier, the collection and the batch of the `cursor` field of a reply.
local function read(reply, field)
  local cursor = reply.cursor
  if type(cursor) ~= "table" or type(cursor.id) ~= "number" or type(cursor.ns) ~= "string"
    or type(cursor[field]) ~= "table" then
    error(core.ProtocolError("mongodb: a reply without its cursor"), 0)
  end
  return cursor.id, cursor.ns:match("^[^%.]*%.(.+)$"), cursor[field]
end

--- Complexity: time O(1), space O(1)
---@param database hecate.mongodb.Database
---@param reply table  the reply of the command that opened the cursor
---@param batch_size? integer
function Cursor:init(database, reply, batch_size)
  self._database = database
  self._id, self._collection, self._batch = read(reply, "firstBatch")
  self._batch_size = batch_size
  self._position = 0
end

--- The next document, or nil after the last one or on a closed cursor (*suspends* when a batch is used up).
---
--- Raises what `hecate.mongodb.Database.command` raises.
--- Complexity: time O(1) within a batch, O(m) across batches, space O(m)
--- m bytes of a batch
---@async
---@return table<string, any>? document
function Cursor:next()
  while true do
    local position = self._position + 1
    local document = self._batch[position]
    if document ~= nil then
      self._position = position
      return document
    end
    if self._id == 0 then return nil end
    local command = bson.document("getMore", bson.int64(self._id), "collection", self._collection)
    if self._batch_size then command = bson.document("getMore", bson.int64(self._id), "collection",
      self._collection, "batchSize", self._batch_size) end
    self._id, self._collection, self._batch = read(self._database:command(command), "nextBatch")
    self._position = 0
  end
end

--- An iterator for a generic `for`, which closes the cursor when the loop ends, however it ends:
--- `for document in users:find():documents() do ... end`.
--- Complexity: time O(1), space O(1)
---@return fun(): table<string, any>? next_document
---@return nil state
---@return nil control
---@return hecate.mongodb.Cursor closing
function Cursor:documents()
  return function() return self:next() end, nil, nil, self
end

--- All the remaining documents, then closes the cursor (*suspends*). The whole result is held in memory.
--- Complexity: time O(n), space O(n)
--- n bytes of the remaining result
---@async
---@return table<string, any>[] documents
function Cursor:all()
  local documents = bson.array()
  for document in self:documents() do documents[#documents + 1] = document end
  return documents
end

--- Closes the cursor (idempotent, *suspends* when the server still holds it). A failure to tell the server is
--- ignored: it expires idle cursors by itself.
--- Complexity: time O(1), space O(1)
---@async
function Cursor:close()
  local id = self._id
  self._id, self._batch, self._position = 0, {}, 0
  if id == 0 then return end
  local command = bson.document("killCursors", self._collection, "cursors", { bson.int64(id) })
  pcall(reactor.shield, KILL_SECONDS, self._database.command, self._database, command)
end

function Cursor:__close() self:close() end

return core.finalise(Cursor)
