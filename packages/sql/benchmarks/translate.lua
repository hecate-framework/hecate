-- Micro-benchmark: what the SQL layer adds to each statement: the translation of a tree (PostgreSQL), the translation
-- of placeholders of a hand-written text, and lending a pooled connection without a health check. No database.
-- Usage: lua packages/sql/benchmarks/translate.lua   (from the repository root)
global <const> package, os, string, print, require, ipairs
for _, name in ipairs({ "core", "reactor", "net", "log", "json", "query", "sql" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end
local query = require("hecate.query")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local tree = query.from(users):selection(users.id:equals(7):conjunction(users.active:equals(true)))
  :projection(users.id, users.email):ordering(users.id:descending()):limit(20)
local descriptor = { dialect = "postgresql" }

local function measure(label, count, body)
  local start = os.clock()
  for _ = 1, count do body() end
  print(string.format("%-34s %9.0f /s", label, count / (os.clock() - start)))
end

measure("translate a selection", 20000, function() sql.dialect.translate(descriptor, tree) end)
measure("translate placeholders", 20000, function()
  sql.translate_placeholders("SELECT id, email FROM users WHERE id = ? AND active = ? ORDER BY id DESC", "dollar")
end)

reactor.Reactor():run(function()
  local pool = sql.Pool({ driver = sql.FakeDriver() --[[@as hecate.sql.Driver]], url = "fake://", health_check = function() return true end })
  local function work() end
  measure("pool: with, health check no-op", 20000, function() pool:with(work) end)
  pool:close()
end)
