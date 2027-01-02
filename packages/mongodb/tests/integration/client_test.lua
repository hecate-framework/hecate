-- The client against a real server (`HECATE_MONGODB_PORT`, and `HECATE_MONGODB_HOST` unless it is local): a service
-- container in integration.yml. Without it the tests are skipped visibly, and fail when `HECATE_REQUIRE_MONGODB=1`.
local test = require("hecate.test")
local reactor = require("hecate.reactor")
local mongodb = require("hecate.mongodb")
local bson = require("hecate.mongodb.bson")
local T = test.Case("MongodbServerTest")

local DATABASE = ("hecate_test_%d_%d"):format(os.time(), math.random(1, 1000000))

-- Runs `fn(collection, client, database)` on an empty database, dropped afterwards.
local function with_collection(self, fn)
  local port = tonumber(os.getenv("HECATE_MONGODB_PORT"))
  if not port then
    if os.getenv("HECATE_REQUIRE_MONGODB") == "1" then self:fail("no MongoDB server: set HECATE_MONGODB_PORT") end
    print("SKIP: no MongoDB server")
    return
  end
  local client <close> = mongodb.Client({ host = os.getenv("HECATE_MONGODB_HOST"), port = port, max_size = 4 })
  local database = client:database(DATABASE)
  local ok, err = pcall(fn, database:collection("items"), client, database)
  database:command({ dropDatabase = 1 })
  if not ok then error(err, 0) end
end

function T:test_documents_are_written_read_changed_and_deleted()
  with_collection(self, function(items)
    local id = items:insert_one(bson.document("name", "pen", "price", 2, "tags", bson.array()))
    local found = items:find_one({ _id = id })
    self:assert_equal("pen", found and found.name)
    self:assert_equal(id:hex(), found and found._id:hex())
    local result = items:update_one({ _id = id }, { ["$set"] = { price = 3 } })
    self:assert_equal(1, result.matched)
    self:assert_equal(1, result.modified)
    result = items:replace_one({ name = "ink" }, { name = "ink" }, { upsert = true })
    self:assert_equal(0, result.matched)
    self:assert_true(result.upserted_id ~= nil)
    self:assert_equal(2, items:count())
    self:assert_equal(2, items:update_many({}, { ["$inc"] = { seen = 1 } }).modified)
    self:assert_equal(1, items:delete_one({ name = "ink" }))
    self:assert_equal(1, items:delete_many({}))
    self:assert_equal(0, items:count({ name = "pen" }))
    self:assert_equal(nil, items:find_one())
  end)
end

function T:test_a_cursor_reads_every_batch_and_one_left_early_is_killed()
  with_collection(self, function(items, _, database)
    local documents = {}
    for n = 1, 250 do documents[n] = { _id = n } end
    self:assert_equal(250, #items:insert_many(documents))
    local total = 0
    for document in items:find({}, { batch_size = 40, sort = { _id = 1 } }):documents() do
      total = total + 1
      self:assert_equal(total, document._id)
    end
    self:assert_equal(250, total)
    for _ in items:find({}, { batch_size = 10 }):documents() do break end
    local metrics = database:command({ serverStatus = 1 }).metrics
    self:assert_equal(0, metrics.cursor.open.total)
    self:assert_equal(10, #items:aggregate({ { ["$match"] = { _id = { ["$lte"] = 10 } } } }, { batch_size = 3 }):all())
  end)
end

function T:test_insert_many_sends_more_than_one_message_can_hold()
  with_collection(self, function(items)
    local documents, text = {}, ("x"):rep(1024 * 1024)
    for n = 1, 60 do documents[n] = { _id = n, text = text } end -- 60 MiB, over the 48 MB of a message
    items:insert_many(documents)
    self:assert_equal(60, items:count())
  end)
end

function T:test_a_duplicated_key_raises_command_error()
  with_collection(self, function(items)
    local err = self:assert_error(function() items:insert_many({ { _id = 1 }, { _id = 2 }, { _id = 1 } }) end,
      { class = mongodb.CommandError })
    self:assert_equal(11000, err.context.code)
    self:assert_equal(3, err.context.index)
    self:assert_equal(2, err.context.count)
  end)
end

function T:test_a_cancelled_operation_does_not_spoil_the_pool()
  with_collection(self, function(items, _, database)
    items:insert_one({ _id = 1 })
    for _ = 1, 6 do
      pcall(reactor.deadline, 0.05, function()
        return database:command(bson.document("find", "items", "filter", { ["$where"] = "sleep(500) || true" }))
      end)
    end
    self:assert_equal(1, items:count())
  end)
end

return require("hecate.core").finalise(T)
