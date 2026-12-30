-- No server (SQLite runs in process, on the worker thread of the connection): large result sets (rows per second and
-- CPU time of the process for narrow, mixed and wide rows) and the round trip of a point query (without and with a
-- parameter), over an in-memory database.
-- Needs the native module (`lua tools/run.lua build-native sqlite`). Option: `HECATE_BENCH_ROWS` (rows of a large result
-- set, default 50000) and `HECATE_BENCH_INLINE=0` (every call on the worker thread, to see what the short reads gain).
-- When the Lua rocks `lsqlite3complete` or `lsqlite3` (the existing bindings of SQLite) or `luasql-sqlite3` are installed
-- (`luarocks install lsqlite3complete`), the same queries are measured through them, for comparison; they are not
-- dependencies of Hecate.
-- Usage: lua packages/sqlite/benchmarks/bulk.lua   (from the repository root)
global <const> package, os, print, require, table, ipairs, tonumber, assert, collectgarbage, pcall, _VERSION
do
  local tree, version = ".hecate/rocks", _VERSION:match("%d+%.%d+")
  package.cpath = tree .. "/lib/lua/" .. version .. "/?.so;" .. package.cpath
end
for _, name in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "sqlite" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end

local reactor = require("hecate.reactor")
local sqlite = require("hecate.sqlite")

local ROWS = tonumber(os.getenv("HECATE_BENCH_ROWS")) or 50000
local ROUNDS, POINT_SECONDS = 5, 2

local function median(samples)
  table.sort(samples)
  return samples[(#samples + 1) // 2]
end

-- The rows come from a recursive expression of the engine, so that no table is needed.
local function rows_of(selection)
  return ("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM r WHERE n < %d) SELECT %s FROM r"):format(ROWS, selection)
end

local wide = {}
for i = 1, 12 do wide[i] = ("printf('%%032x', n * %d) AS c%d"):format(i + 1, i) end

local shapes = {
  { "narrow", rows_of("n AS a, n * 2 AS b") },
  { "mixed", rows_of("n AS id, 'name-' || n AS name, n / 3e0 AS score, n % 2 = 0 AS flag,"
    .. " datetime(1709212455 + n, 'unixepoch') AS at") },
  { "wide", rows_of(table.concat(wide, ", ")) },
}

-- Other bindings of SQLite, when installed: one entry per binding, each with the same three operations.
local others = {}
local ok, lsqlite3 = pcall(require, "lsqlite3complete")
if not ok then ok, lsqlite3 = pcall(require, "lsqlite3") end
if ok then
  local db = lsqlite3.open_memory()
  others[#others + 1] = { name = "lsqlite3 " .. lsqlite3.lversion() .. " (SQLite " .. lsqlite3.version() .. ")",
    bulk = function(text)
      local out = {}
      for row in db:nrows(text) do out[#out + 1] = row end
      return out
    end,
    point = function() for _ in db:nrows("SELECT 1 + 1") do end end,
    parameter = function()
      local statement = db:prepare("SELECT CAST(? AS INTEGER) + 1")
      statement:bind_values(41)
      for _ in statement:nrows() do end
      statement:finalize()
    end }
end
local luasql
ok, luasql = pcall(require, "luasql.sqlite3")
if ok then
  local connection = luasql.sqlite3():connect(":memory:")
  others[#others + 1] = { name = luasql._VERSION,
    bulk = function(text)
      local cursor, out = connection:execute(text), {}
      local row = cursor:fetch({}, "a")
      while row do
        out[#out + 1] = row
        row = cursor:fetch({}, "a")
      end
      cursor:close()
      return out
    end,
    point = function() local cursor = connection:execute("SELECT 1 + 1"); cursor:fetch(); cursor:close() end,
    parameter = function() local cursor = connection:execute("SELECT CAST(41 AS INTEGER) + 1"); cursor:fetch(); cursor:close() end }
end

reactor.run(function()
  -- `HECATE_BENCH_INLINE=0` sends every call to the worker thread (no short reads on the calling thread), for comparison.
  local connection <close> = sqlite.connect("sqlite://:memory:", nil, { inline = os.getenv("HECATE_BENCH_INLINE") ~= "0" })
  print(("# SQLite %s, %d rows per large result set"):format(connection:descriptor().version, ROWS))

  for _, shape in ipairs(shapes) do
    local name, text = shape[1], shape[2]
    connection:query(text) -- warm up
    local wall, cpu = {}, {}
    for i = 1, ROUNDS do
      collectgarbage()
      local started, cpu_started = reactor.now(), os.clock()
      local result = connection:query(text)
      cpu[i], wall[i] = os.clock() - cpu_started, reactor.now() - started
      assert(result:count() == ROWS)
    end
    print(("bulk %s hecate rows/s %.0f"):format(name, ROWS / median(wall)))
    print(("bulk %s hecate client cpu %.0f ms"):format(name, median(cpu) * 1000))
  end

  local function rate(step)
    step()
    local count, started = 0, reactor.now()
    repeat
      step()
      count = count + 1
    until reactor.now() - started >= POINT_SECONDS
    return count / (reactor.now() - started)
  end
  print(("point hecate %.0f queries/s"):format(rate(function() connection:query("SELECT 1 + 1") end)))
  print(("point hecate with a parameter %.0f queries/s"):format(
    rate(function() connection:query("SELECT CAST(? AS INTEGER) + 1", { 41 }) end)))

  for _, other in ipairs(others) do
    for _, shape in ipairs(shapes) do
      local name, text = shape[1], shape[2]
      other.bulk(text) -- warm up
      local cpu = {}
      for i = 1, ROUNDS do
        collectgarbage()
        local started = os.clock()
        assert(#other.bulk(text) == ROWS)
        cpu[i] = os.clock() - started
      end
      print(("bulk %s %s rows/s %.0f"):format(name, other.name, ROWS / median(cpu)))
    end
    print(("point %s %.0f queries/s"):format(other.name, rate(other.point)))
    print(("point %s with a parameter %.0f queries/s"):format(other.name, rate(other.parameter)))
  end
end)
