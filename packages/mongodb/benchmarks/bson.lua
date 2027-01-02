-- Micro-benchmark: the BSON codec of `mongodb` (no server): a document of a typical result, encoded and decoded.
-- Usage: lua packages/mongodb/benchmarks/bson.lua   (from the repository root)
global <const> _VERSION, package, string, print, require, ipairs, os
for _, name in ipairs({ "core", "mongodb" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end
local bson = require("hecate.mongodb.bson")

local COUNT = 20000

local function measure(label, body)
  local start = os.clock()
  for _ = 1, COUNT do body() end
  print(string.format("%s %.0f documents/s", label, COUNT / (os.clock() - start)))
end

local document = bson.document("_id", bson.ObjectId(), "name", "Ada Lovelace", "email", "ada@example.org",
  "active", true, "score", 12.5, "visits", 42, "created_at", bson.DateTime(1700000000000),
  "tags", { "admin", "author" }, "address", bson.document("city", "London", "postcode", "W1"))
local wire = bson.encode(document)

measure("encode", function() bson.encode(document) end)
measure("decode", function() bson.decode(wire) end)
local decoded = bson.decode(wire)
measure("encode a decoded document", function() bson.encode(decoded) end)
