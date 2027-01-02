-- End to end against a real MySQL or MariaDB server: large result sets (rows per second and CPU time of the process for
-- narrow, mixed and wide rows) and the round trip of a point query (without and with a parameter).
-- Needs the native module (`lua tools/run.lua build-native mysql`) and `HECATE_MYSQL_URL` (for example
-- `mysql://root:secret@127.0.0.1:3306/test`); prints one line and stops without it. Option: `HECATE_BENCH_ROWS` (rows of a
-- large result set, default 50000).
-- Usage: HECATE_MYSQL_URL=... lua packages/mysql/benchmarks/bulk.lua   (from the repository root)
global <const> package, os, print, require, table, ipairs, tonumber, assert, collectgarbage, _VERSION
do
  local tree, version = ".hecate/rocks", _VERSION:match("%d+%.%d+")
  package.cpath = tree .. "/lib/lua/" .. version .. "/?.so;" .. package.cpath
end
for _, name in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "mysql" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end

local url = os.getenv("HECATE_MYSQL_URL")
if not url then
  print("bulk: set HECATE_MYSQL_URL to measure against a real server")
  return
end

local reactor = require("hecate.reactor")
local mysql = require("hecate.mysql")

local ROWS = tonumber(os.getenv("HECATE_BENCH_ROWS")) or 50000
local ROUNDS, POINT_SECONDS = 5, 2

local function median(samples)
  table.sort(samples)
  return samples[(#samples + 1) // 2]
end

-- The rows come from a recursive expression of the server, so that no table is needed.
local function rows_of(selection)
  return ("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM r WHERE n < %d) SELECT %s FROM r"):format(ROWS, selection)
end

local wide = {}
for i = 1, 12 do wide[i] = ("MD5(CONCAT(n, '%d')) AS c%d"):format(i, i) end

local shapes = {
  { "narrow", rows_of("n AS a, n * 2 AS b") },
  { "mixed", rows_of("n AS id, CONCAT('name-', n) AS name, n / 3e0 AS score, n % 2 = 0 AS flag,"
    .. " TIMESTAMP('2024-02-29 13:14:15') + INTERVAL n SECOND AS at") },
  { "wide", rows_of(table.concat(wide, ", ")) },
}

reactor.run(function()
  local connection <close> = mysql.connect(url)
  -- the bound on the depth of a recursive expression has another name on each server
  local depth = connection:is_mariadb() and "max_recursive_iterations" or "cte_max_recursion_depth"
  connection:query(("SET SESSION %s = %d"):format(depth, ROWS + 1))
  print(("# server %s, %d rows per large result set"):format(connection:server_version(), ROWS))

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
    print(("bulk %s hecate %.0f rows/s"):format(name, ROWS / median(wall)))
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
    rate(function() connection:query("SELECT CAST(? AS SIGNED) + 1", { 41 }) end)))
end)
