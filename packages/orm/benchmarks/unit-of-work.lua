---@diagnostic disable: assign-type-mismatch
-- Micro-benchmark: the unit of work of `orm` on the fake driver (no network, no database): the commit of
-- many inserts, the commit of many updates (snapshot comparison of every managed entity) and a commit with no change.
-- Usage: lua packages/orm/benchmarks/unit-of-work.lua   (from the repository root)
global <const> _VERSION, package, string, print, require, ipairs
for _, name in ipairs({ "core", "reactor", "net", "log", "json", "schema", "query", "sql", "orm" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end
local version = _VERSION:match("%d+%.%d+")
for _, tree in ipairs({ ".hecate/rocks", "spikes/rocks" }) do
  package.cpath = tree .. "/lib/lua/" .. version .. "/?.so;" .. package.cpath
end
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local orm = require("hecate.orm")

local COUNT = 2000

local Item = core.class("Item", nil, { implements = { orm.Entity } })
function Item.entity()
  return orm.entity({ relation = "items", key = { "id" }, generated = { "id" },
    attributes = { id = schema.integer(), name = schema.string(), score = schema.integer() } })
end
core.finalise(Item)

local function session()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  local pool = sql.Pool({ driver = driver, url = "fake://", max_size = 2 })
  return driver, pool
end

local function measure(label, count, unit, body)
  reactor.run(function()
    local start = reactor.now()
    body()
    print(string.format("%s %.0f %s", label, count / (reactor.now() - start), unit))
  end)
end

measure("commit of inserts", COUNT, "entities/s", function()
  local driver, pool = session()
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 1 }))
  local uow <close> = orm.UnitOfWork(pool)
  for i = 1, COUNT do
    local item = uow:add(core.allocate(Item))
    item.name, item.score = "item" .. i, i
  end
  uow:commit()
end)

reactor.run(function()
  local driver, pool = session()
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 1 }))
  local uow <close> = orm.UnitOfWork(pool)
  local items = {}
  for i = 1, COUNT do
    items[i] = uow:add(core.allocate(Item))
    items[i].name, items[i].score = "item" .. i, i
  end
  uow:commit()
  local start = reactor.now()
  for _ = 1, 10 do uow:commit() end
  print(string.format("commit with no change %.0f entities/s", 10 * COUNT / (reactor.now() - start)))
end)

reactor.run(function()
  local driver, pool = session()
  driver:respond("^INSERT", sql.ResultSet({ columns = {}, rows = {}, last_insert_id = 1 }))
  local uow <close> = orm.UnitOfWork(pool)
  local items = {}
  for i = 1, COUNT do
    items[i] = uow:add(core.allocate(Item))
    items[i].name, items[i].score = "item" .. i, i
  end
  uow:commit()
  local start = reactor.now()
  for i = 1, COUNT do items[i].score = items[i].score + 1 end
  uow:commit()
  print(string.format("commit of updates %.0f entities/s", COUNT / (reactor.now() - start)))
end)
