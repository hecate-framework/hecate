-- Micro-benchmark: building expression trees (what a repository does for each request) and walking them (what every
-- translator does before it writes a statement). No dialect and no database.
-- Usage: lua packages/query/benchmarks/build.lua   (from the repository root)
global <const> package, os, string, print, require, ipairs, table
for _, name in ipairs({ "core", "query" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end
local query = require("hecate.query")
local interface = require("hecate.query.evaluator_interface")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })

local function measure(label, count, body)
  local start = os.clock()
  for _ = 1, count do body() end
  print(string.format("%-34s %9.0f /s", label, count / (os.clock() - start)))
end

local function select_one()
  return query.from(users):selection(users.id:equals(7):conjunction(users.active:equals(true)))
    :projection(users.id, users.email):ordering(users.id:descending()):limit(20)
end

local tree = select_one()
local function ignore() end

local tuples, items = {}, {}
for index = 1, 1000 do
  tuples[index] = { "user@example.org", true }
  items[index] = index
end

measure("build a selection", 20000, select_one)
measure("walk_all of that selection", 20000, function() interface.walk_all(tree, ignore) end)
measure("build in_list, a thousand items", 100, function() return users.id:in_list(items) end)
measure("build insert, a thousand tuples", 50, function()
  return query.insert(users, { "email", "active" }):values(table.unpack(tuples))
end)
