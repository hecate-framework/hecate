---@diagnostic disable: param-type-mismatch, missing-parameter  -- the tests pass invalid arguments on purpose
-- The client (pool, collections, cursors) against a scripted server on the loopback address.
local test = require("hecate.test")
local core = require("hecate.core")
local net = require("hecate.net")
local reactor = require("hecate.reactor")
local mongodb = require("hecate.mongodb")
local bson = require("hecate.mongodb.bson")
local T = test.Case("MongodbClientTest")

-- Reads one OP_MSG request: the command, with the documents of a sequence section under its name.
local function read_request(reader)
  local header = reader:read_exact(4)
  local data = header .. reader:read_exact(string.unpack("<i4", header) - 4)
  local _, request_id, _, _, _, position = string.unpack("<i4i4i4i4I4", data)
  local command
  while position <= #data do
    local kind = data:byte(position)
    position = position + 1
    if kind == 0 then
      local length = string.unpack("<i4", data, position)
      command = bson.decode(data:sub(position, position + length - 1))
      position = position + length
    else
      local last = position + string.unpack("<i4", data, position) - 1
      local name, at = string.unpack("<z", data, position + 4)
      local documents = {}
      while at <= last do
        local length = string.unpack("<i4", data, at)
        documents[#documents + 1] = bson.decode(data:sub(at, at + length - 1))
        at = at + length
      end
      command[name], position = documents, last + 1
    end
  end
  return command, request_id
end

-- Runs `fn(client, commands, server)` with a server that answers each command with `answer(command, n)`.
local function with_server(answer, fn, options)
  local listener <close> = net.listen("127.0.0.1", 0)
  local commands, server = {}, { connections = 0 }
  local accepting = reactor.fork(function()
    while true do
      -- ends with an error when the listener is closed at the end of the test
      local accepted, peer = pcall(listener.accept, listener)
      if not accepted then return end
      server.connections = server.connections + 1
      reactor.fork(function()
        local owned <close> = peer
        -- ends with an error when the client hangs up
        pcall(function()
        local reader = net.BufferedReader(owned)
        while true do
          local command, request_id = read_request(reader)
          local reply
          if command.hello then
            reply = { ok = 1, maxWriteBatchSize = server.batch, maxMessageSizeBytes = server.message_bytes }
          else
            commands[#commands + 1] = command
            reply = answer(command, #commands)
          end
          local body = bson.encode(reply)
          owned:write(string.pack("<i4i4i4i4I4B", 21 + #body, 1, request_id, 2013, 0, 0) .. body)
        end
        end)
      end)
    end
  end)
  local given = { port = listener:local_address().port }
  for key, value in pairs(options or {}) do given[key] = value end
  local client <close> = mongodb.Client(given)
  local ok, err = pcall(fn, client, commands, server)
  accepting:cancel()
  if not ok then error(err, 0) end
end

local function cursor_reply(id, field, documents)
  return { ok = 1, cursor = bson.document("id", bson.int64(id), "ns", "shop.users", field, bson.array(documents)) }
end

function T:test_insert_one_generates_an_identifier_without_changing_the_document()
  with_server(function() return { ok = 1, n = 1 } end, function(client, commands)
    local document = { name = "Ada" }
    local id = client:database("shop"):collection("users"):insert_one(document)
    self:assert_equal(nil, document._id)
    self:assert_equal("users", commands[1].insert)
    self:assert_equal("shop", commands[1]["$db"])
    self:assert_equal(id:hex(), commands[1].documents[1]._id:hex())
    self:assert_equal("Ada", commands[1].documents[1].name)
    self:assert_equal(7, client:database("shop"):collection("users"):insert_one({ _id = 7 }))
  end)
end

function T:test_insert_many_splits_into_the_batches_the_server_accepts()
  with_server(function(command) return { ok = 1, n = #command.documents } end, function(client, commands, server)
    server.batch = 2
    local ids = client:database("shop"):collection("users"):insert_many({ { _id = 1 }, { _id = 2 }, { _id = 3 } })
    self:assert_equal(3, #ids)
    self:assert_equal(2, #commands)
    self:assert_equal(2, #commands[1].documents)
    self:assert_equal(3, commands[2].documents[1]._id)
  end)
end

function T:test_a_write_error_raises_command_error_with_its_position_among_all_documents()
  with_server(function(command, n)
    if n == 1 then return { ok = 1, n = #command.documents } end
    return { ok = 1, n = 0, writeErrors = bson.array({ { index = 0, code = 11000, errmsg = "duplicate key" } }) }
  end, function(client, _, server)
    server.batch = 2
    local err = self:assert_error(function()
      client:database("shop"):collection("users"):insert_many({ { _id = 1 }, { _id = 2 }, { _id = 1 } })
    end, { class = mongodb.CommandError })
    self:assert_equal(11000, err.context.code)
    self:assert_equal(3, err.context.index)
    self:assert_equal(2, err.context.count)
    self:assert_equal("insert", err.context.command)
  end)
end

function T:test_a_write_concern_error_raises_command_error()
  with_server(function()
    return { ok = 1, n = 1, writeConcernError = { code = 64, codeName = "WriteConcernFailed", errmsg = "timeout" } }
  end, function(client)
    local err = self:assert_error(function() client:database("s"):collection("c"):insert_one({}) end,
      { class = mongodb.CommandError })
    self:assert_equal(64, err.context.code)
  end)
end

function T:test_updates_and_deletions_report_what_they_did()
  local upserted = bson.ObjectId()
  with_server(function(command)
    if command.delete then return { ok = 1, n = 4 } end
    if command.updates[1].upsert then
      return { ok = 1, n = 1, nModified = 0, upserted = bson.array({ { index = 0, _id = upserted } }) }
    end
    return { ok = 1, n = 3, nModified = 2 }
  end, function(client, commands)
    local users = client:database("shop"):collection("users")
    local result = users:update_many({ age = 1 }, { ["$inc"] = { age = 1 } })
    self:assert_equal(3, result.matched)
    self:assert_equal(2, result.modified)
    self:assert_equal(true, commands[1].updates[1].multi)
    result = users:replace_one({ _id = 1 }, { name = "x" }, { upsert = true })
    self:assert_equal(0, result.matched)
    self:assert_equal(upserted:hex(), result.upserted_id:hex())
    self:assert_equal(4, users:delete_many({}))
    self:assert_equal(0, commands[3].deletes[1].limit)
    users:delete_one({ _id = 1 })
    self:assert_equal(1, commands[4].deletes[1].limit)
  end)
end

function T:test_what_could_lose_data_is_refused_before_anything_is_sent()
  with_server(function() return { ok = 1 } end, function(client, commands)
    local users = client:database("shop"):collection("users")
    local refused = {
      function() users:delete_many() end,
      function() users:delete_one(nil) end,
      function() users:update_one({}, { name = "x" }) end,       -- would replace the document
      function() users:update_one({}, {}) end,
      function() users:replace_one({}, { ["$set"] = { a = 1 } }) end,
      function() users:find({}, { sort = { a = 1, b = 1 } }) end, -- the order of a sort counts
      function() users:find({}, { limit = 0 }) end,
      function() users:find({}, { batchSize = 1 }) end,
      function() users:insert_many({}) end,
      function() users:aggregate({ a = 1 }) end,
      function() client:database("shop"):collection("") end,
      function() client:database("") end,
    }
    for _, call in ipairs(refused) do self:assert_error(call, { class = core.ArgumentError }) end
    self:assert_equal(0, #commands)
  end)
end

function T:test_a_cursor_reads_its_batches_and_is_not_killed_once_exhausted()
  with_server(function(command)
    if command.find then return cursor_reply(42, "firstBatch", { { n = 1 }, { n = 2 } }) end
    return cursor_reply(0, "nextBatch", { { n = 3 } })
  end, function(client, commands)
    local seen = {}
    local users = client:database("shop"):collection("users")
    for document in users:find({}, { batch_size = 2, sort = { n = 1 }, skip = 1, projection = { n = 1 } }):documents() do
      seen[#seen + 1] = document.n
    end
    self:assert_equal("1,2,3", table.concat(seen, ","))
    self:assert_equal(2, commands[1].batchSize)
    self:assert_equal(1, commands[1].skip)
    self:assert_equal(42, commands[2].getMore)
    self:assert_equal("users", commands[2].collection)
    self:assert_equal(2, #commands)
  end)
end

function T:test_a_cursor_left_early_is_killed_once()
  with_server(function(command)
    if command.killCursors then return { ok = 1 } end
    return cursor_reply(42, "firstBatch", { { n = 1 }, { n = 2 } })
  end, function(client, commands)
    local cursor = client:database("shop"):collection("users"):find()
    for _ in cursor:documents() do break end
    self:assert_equal("users", commands[2].killCursors)
    self:assert_equal(42, commands[2].cursors[1])
    cursor:close()
    self:assert_equal(2, #commands)
    self:assert_equal(nil, cursor:next())
  end)
end

function T:test_find_one_asks_for_a_single_batch_of_one()
  with_server(function() return cursor_reply(0, "firstBatch", {}) end, function(client, commands)
    self:assert_equal(nil, client:database("shop"):collection("users"):find_one({ n = 1 }))
    self:assert_equal(1, commands[1].limit)
    self:assert_equal(true, commands[1].singleBatch)
  end)
end

function T:test_count_and_aggregate_run_a_pipeline()
  with_server(function(command)
    local group = command.pipeline[#command.pipeline]
    return cursor_reply(0, "firstBatch", group and group["$group"] and { { n = 5 } } or {})
  end, function(client, commands)
    local users = client:database("shop"):collection("users")
    self:assert_equal(5, users:count({ active = true }))
    self:assert_equal(true, commands[1].pipeline[1]["$match"].active)
    self:assert_equal(0, #users:aggregate({}):all())
  end)
end

function T:test_a_reply_without_its_cursor_is_a_protocol_error()
  with_server(function() return { ok = 1 } end, function(client)
    self:assert_error(function() client:database("s"):collection("c"):find() end, { class = core.ProtocolError })
  end)
end

function T:test_the_pool_reuses_connections_and_never_exceeds_its_size()
  with_server(function()
    reactor.sleep(0.01)
    return { ok = 1 }
  end, function(client, _, server)
    local database = client:database("admin")
    reactor.scope(function(scope)
      for _ = 1, 6 do scope:fork(function() database:command({ ping = 1 }) end) end
    end)
    database:command({ ping = 1 })
    self:assert_equal(2, server.connections)
  end, { max_size = 2 })
end

function T:test_waiting_too_long_for_a_connection_raises_pool_timeout_error()
  with_server(function()
    reactor.sleep(0.2)
    return { ok = 1 }
  end, function(client)
    local database = client:database("admin")
    local first = reactor.fork(function() database:command({ ping = 1 }) end)
    reactor.sleep(0.02)
    self:assert_error(function() database:command({ ping = 1 }) end, { class = mongodb.PoolTimeoutError })
    reactor.join(first)
    database:command({ ping = 1 })
  end, { max_size = 1, acquire_timeout = 0.05 })
end

function T:test_a_closed_client_refuses_work_and_checks_its_options()
  with_server(function() return { ok = 1 } end, function(client)
    client:close()
    client:close()
    self:assert_error(function() client:database("a"):command({ ping = 1 }) end, { class = core.StateError })
  end)
  for _, bad in ipairs({ { max_size = 0 }, { max_size = 1.5 }, { acquire_timeout = 0 }, { password = "x" } }) do
    self:assert_error(function() mongodb.Client(bad) end, { class = core.ArgumentError })
  end
end

return require("hecate.core").finalise(T)
