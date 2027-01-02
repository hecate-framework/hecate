-- A command is a document whose first key is its name: `bson.document` keeps
-- the order. What is decoded reads like any table and is written back with the
-- same order and types.
local bson = require("hecate.mongodb.bson")

local command = bson.document("find", "users", "filter", { active = true }, "limit", bson.int64(10))
local wire = bson.encode(command)
local received = bson.decode(wire)
print(received.find, received.filter.active, received.limit)
-- Prints: users	true	10
print(bson.encode(received) == wire)
-- Prints: true
