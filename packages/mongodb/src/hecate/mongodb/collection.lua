-- The operations on one collection, each a database command.
global <const> require, type, error, pairs, next, ipairs, math, tostring, string, table

local core = require("hecate.core")
local bson = require("hecate.mongodb.bson")
local Cursor = require("hecate.mongodb.cursor")
local errors = require("hecate.mongodb.errors")

-- maxWriteBatchSize of the server, until it says otherwise
local MAX_BATCH = 100000
-- room left in a message for its header, the command and the section of the documents
local ENVELOPE_BYTES = 16 * 1024

--- A collection of a database (made by `database:collection(name)`). Nothing is sent until an operation is called,
--- and the server creates a collection on its first insertion.
---
--- A filter, an update and a pipeline are the documents of MongoDB. Every operation *suspends* and raises
--- `hecate.mongodb.CommandError` when the server refuses it or part of it.
---@class hecate.mongodb.Collection
---@field name string
---@overload fun(database: hecate.mongodb.Database, name: string): hecate.mongodb.Collection
local Collection = core.class("Collection")

--- Complexity: time O(1), space O(1)
---@param database hecate.mongodb.Database
---@param name string
function Collection:init(database, name)
  self._database = database
  self.name = name
end

local function refuse(operation, message) error(core.ArgumentError(("mongodb.Collection.%s: %s"):format(operation, message)), 0) end

local function check_options(operation, options, allowed)
  if options == nil then return {} end
  if type(options) ~= "table" then refuse(operation, "the options are a table") end
  for key in pairs(options) do
    if not allowed[key] then refuse(operation, "unknown option " .. tostring(key)) end
  end
  return options
end

-- The filter of a write has no default: an omitted one would match every document.
local function required(operation, filter)
  if type(filter) ~= "table" then refuse(operation, "expected a filter, a table ({} matches every document)") end
  return filter
end

local function count_of(operation, options, name, minimum)
  local value = options[name]
  if value ~= nil and (math.type(value) ~= "integer" or value < minimum) then
    refuse(operation, name .. " must be an integer of at least " .. minimum)
  end
  return value
end

-- The command document from keys and values in turn; a pair whose value is nil is left out.
local function command_of(...)
  local given, pairs_of = table.pack(...), {}
  for i = 1, given.n, 2 do
    if given[i + 1] ~= nil then
      pairs_of[#pairs_of + 1] = given[i]
      pairs_of[#pairs_of + 1] = given[i + 1]
    end
  end
  return bson.document(table.unpack(pairs_of))
end

-- Raises what a write command reports beside `ok`: the write errors and the write concern error. `offset` and `done`
-- count the documents of the earlier batches.
local function check_write(reply, command, offset, done)
  local first = reply.writeErrors and reply.writeErrors[1]
  local failure = first or reply.writeConcernError
  if failure == nil then return end
  local text = type(failure.errmsg) == "string" and failure.errmsg or "the server refused the write"
  error(errors.CommandError({ message = "mongodb: " .. text, context = { code = failure.code,
    code_name = failure.codeName, command = command, index = first and offset + first.index + 1,
    count = done + (reply.n or 0) } }), 0)
end

-- The bytes of a document to insert and its identifier, generated in front of the others when it has none.
local function with_identifier(operation, document)
  if type(document) ~= "table" then refuse(operation, "expected a document, a table") end
  local encoded = bson.encode(document)
  local id = document._id
  if id ~= nil then return encoded, id end
  id = bson.ObjectId()
  local element = "\7_id\0" .. id.bytes
  return string.pack("<i4", #encoded + #element) .. element .. encoded:sub(5), id
end

---@async
local function insert(self, encoded)
  local description = self._database:_description()
  local batch = description.maxWriteBatchSize or MAX_BATCH
  local bytes = (description.maxMessageSizeBytes or 48000000) - ENVELOPE_BYTES
  local first, done = 1, 0
  while first <= #encoded do
    local last, size = first, #encoded[first]
    while last < #encoded and last - first + 1 < batch and size + #encoded[last + 1] <= bytes do
      last = last + 1
      size = size + #encoded[last]
    end
    local reply = self._database:_send(command_of("insert", self.name), "documents",
      table.concat(encoded, "", first, last))
    check_write(reply, "insert", first - 1, done)
    done = done + (reply.n or 0)
    first = last + 1
  end
end

--- Inserts one document and returns its `_id`, generated when it has none (the table given is not changed).
--- Complexity: time O(n log n), space O(n)
--- n size of the document
---@async
---@param document table<string, any>
---@return any id
function Collection:insert_one(document)
  local encoded, id = with_identifier("insert_one", document)
  insert(self, { encoded })
  return id
end

--- Inserts documents, in as many batches as the server requires, and returns their `_id`s. The insertion stops at the
--- first failure and is not atomic: `context.count` of the error says how many documents were inserted, and
--- `context.index` which one was refused.
--- Complexity: time O(n log n), space O(n)
--- n total size of the documents
---@async
---@param documents table<string, any>[]
---@return any[] ids
function Collection:insert_many(documents)
  if type(documents) ~= "table" or documents[1] == nil then
    refuse("insert_many", "expected a sequence of documents that is not empty")
  end
  local encoded, ids = {}, {}
  for index, document in ipairs(documents) do encoded[index], ids[index] = with_identifier("insert_many", document) end
  insert(self, encoded)
  return ids
end

local FIND_OPTIONS = { projection = true, sort = true, skip = true, limit = true, batch_size = true }

local function find_command(operation, name, filter, options)
  local sort = options.sort
  if type(sort) == "table" and next(sort, next(sort)) ~= nil and not bson._has_order(sort) then
    refuse(operation, "a sort of several keys needs their order: build it with bson.document")
  end
  return command_of("find", name, "filter", filter or {}, "projection", options.projection, "sort", sort,
    "skip", count_of(operation, options, "skip", 0), "limit", count_of(operation, options, "limit", 1),
    "batchSize", count_of(operation, options, "batch_size", 1))
end

--- Options of `find`.
---@class hecate.mongodb.FindOptions
---@field projection? table<string, any>
---@field sort? table<string, any>  several keys are given with `bson.document`
---@field skip? integer
---@field limit? integer
---@field batch_size? integer  documents per exchange with the server

--- The documents that match `filter` (every document by default), as a cursor.
--- Complexity: time O(n log n + m), space O(n + m)
--- n size of the command
--- m bytes of the first batch
---@async
---@param filter? table<string, any>
---@param options? hecate.mongodb.FindOptions
---@return hecate.mongodb.Cursor
function Collection:find(filter, options)
  local given = check_options("find", options, FIND_OPTIONS)
  local reply = self._database:command(find_command("find", self.name, filter, given))
  return Cursor(self._database, reply, given.batch_size)
end

--- The first document that matches `filter`, or nil.
--- Complexity: time O(n log n + m), space O(n + m)
--- n size of the command
--- m bytes of the document
---@async
---@param filter? table<string, any>
---@param options? { projection?: table<string, any>, sort?: table<string, any>, skip?: integer }
---@return table<string, any>? document
function Collection:find_one(filter, options)
  local given = check_options("find_one", options, { projection = true, sort = true, skip = true })
  local command = find_command("find_one", self.name, filter,
    { projection = given.projection, sort = given.sort, skip = given.skip, limit = 1 })
  local reply = self._database:command(command_of("find", command.find, "filter", command.filter,
    "projection", command.projection, "sort", command.sort, "skip", command.skip, "limit", 1, "singleBatch", true))
  return Cursor(self._database, reply):next()
end

--- The results of an aggregation pipeline, a sequence of stages, as a cursor.
--- Complexity: time O(n log n + m), space O(n + m)
--- n size of the pipeline
--- m bytes of the first batch
---@async
---@param pipeline table<string, any>[]
---@param options? { batch_size?: integer }
---@return hecate.mongodb.Cursor
function Collection:aggregate(pipeline, options)
  local given = check_options("aggregate", options, { batch_size = true })
  if type(pipeline) ~= "table" or (pipeline[1] == nil and next(pipeline) ~= nil) then
    refuse("aggregate", "expected a pipeline, a sequence of stages")
  end
  local batch_size = count_of("aggregate", given, "batch_size", 1)
  local reply = self._database:command(command_of("aggregate", self.name, "pipeline", bson.array(pipeline),
    "cursor", batch_size and { batchSize = batch_size } or {}))
  return Cursor(self._database, reply, batch_size)
end

--- The number of documents that match `filter` (every document by default), counted by the server.
--- Complexity: time O(n log n), space O(n)
--- n size of the filter
---@async
---@param filter? table<string, any>
---@return integer count
function Collection:count(filter)
  local result = self:aggregate({
    { ["$match"] = filter or {} },
    { ["$group"] = { _id = 1, n = { ["$sum"] = 1 } } },
  }):all()[1]
  return result and result.n or 0
end

--- What an update did.
---@class hecate.mongodb.UpdateResult
---@field matched integer  documents that matched the filter
---@field modified integer  documents that changed
---@field upserted_id? any  `_id` of the document that `upsert` inserted

---@async
local function update(self, operation, filter, change, options, multiple)
  local given = check_options(operation, options, { upsert = true })
  if given.upsert ~= nil and type(given.upsert) ~= "boolean" then refuse(operation, "upsert must be a boolean") end
  local statement = command_of("q", required(operation, filter), "u", change, "multi", multiple,
    "upsert", given.upsert)
  local reply = self._database:command(command_of("update", self.name, "updates", { statement }))
  check_write(reply, "update", 0, 0)
  local upserted = reply.upserted and reply.upserted[1]
  return { matched = (reply.n or 0) - (upserted and 1 or 0), modified = reply.nModified or 0,
    upserted_id = upserted and upserted._id }
end

local function starts_with_dollar(key) return type(key) == "string" and key:byte(1) == 36 end

-- Operators (`$set`, ...) or an aggregation pipeline: a plain document here would replace the matched one.
local function check_change(operation, change)
  if type(change) == "table" and change[1] ~= nil then return end
  local key = type(change) == "table" and next(change)
  while key do
    if not starts_with_dollar(key) then break end
    key = next(change, key)
    if key == nil then return end
  end
  refuse(operation, "expected update operators ($set, ...) or a pipeline; replace_one replaces a document")
end

--- Changes the first document that matches `filter`.
--- Complexity: time O(n log n), space O(n)
--- n size of the command
---@async
---@param filter table<string, any>
---@param change table  update operators or a pipeline
---@param options? { upsert?: boolean }
---@return hecate.mongodb.UpdateResult
function Collection:update_one(filter, change, options)
  check_change("update_one", change)
  return update(self, "update_one", filter, change, options, false)
end

--- Changes every document that matches `filter`.
--- Complexity: time O(n log n), space O(n)
--- n size of the command
---@async
---@param filter table<string, any>
---@param change table  update operators or a pipeline
---@param options? { upsert?: boolean }
---@return hecate.mongodb.UpdateResult
function Collection:update_many(filter, change, options)
  check_change("update_many", change)
  return update(self, "update_many", filter, change, options, true)
end

--- Replaces the first document that matches `filter`, keeping its `_id`.
--- Complexity: time O(n log n), space O(n)
--- n size of the command
---@async
---@param filter table<string, any>
---@param document table<string, any>
---@param options? { upsert?: boolean }
---@return hecate.mongodb.UpdateResult
function Collection:replace_one(filter, document, options)
  if type(document) ~= "table" or document[1] ~= nil then refuse("replace_one", "expected a document, a table") end
  for key in pairs(document) do
    if starts_with_dollar(key) then refuse("replace_one", "an update operator is given to update_one") end
  end
  return update(self, "replace_one", filter, document, options, false)
end

---@async
local function delete(self, operation, filter, limit)
  local statement = command_of("q", required(operation, filter), "limit", limit)
  local reply = self._database:command(command_of("delete", self.name, "deletes", { statement }))
  check_write(reply, "delete", 0, 0)
  return reply.n or 0
end

--- Deletes the first document that matches `filter` and returns how many were deleted (0 or 1).
--- Complexity: time O(n log n), space O(n)
--- n size of the filter
---@async
---@param filter table<string, any>
---@return integer count
function Collection:delete_one(filter) return delete(self, "delete_one", filter, 1) end

--- Deletes every document that matches `filter` and returns how many.
--- Complexity: time O(n log n), space O(n)
--- n size of the filter
---@async
---@param filter table<string, any>  `{}` deletes all the documents
---@return integer count
function Collection:delete_many(filter) return delete(self, "delete_many", filter, 0) end

return core.finalise(Collection)
