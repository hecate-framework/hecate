-- End to end against a real PostgreSQL server: large result sets (rows per second and CPU time of the client for narrow, mixed and
-- wide rows) and the round trip of a point query (cached, prepared), each next to a libpq client of the same server (`psql`,
-- `pgbench`) when they are on the PATH. Those two only move text and build no Lua values, so they are a floor for the server and
-- the protocol, not a measure of what a libpq wrapper would cost Hecate: that comparison is in `docs/spikes/OQ-193.md`.
-- Needs the native module (`lua tools/run.lua build-native postgresql`) and `HECATE_POSTGRESQL_URL` (for example `postgresql://postgres@127.0.0.1:5432/postgres`, trust or SCRAM); prints one line and
-- stops without it. Option: `HECATE_BENCH_ROWS` (rows of a large result set, default 200000).
-- Usage: HECATE_POSTGRESQL_URL=... lua packages/postgresql/benchmarks/bulk.lua   (from the repository root)
global <const> package, os, string, print, require, table, ipairs, math, io, tonumber, assert, collectgarbage, _VERSION
do
  local tree, version = ".hecate/rocks", _VERSION:match("%d+%.%d+")
  package.cpath = tree .. "/lib/lua/" .. version .. "/?.so;" .. package.cpath
end
for _, name in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "postgresql" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(name, name) .. package.path
end

local url = os.getenv("HECATE_POSTGRESQL_URL")
if not url then
  print("bulk: set HECATE_POSTGRESQL_URL to measure against a real server")
  return
end

local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")

local ROWS = tonumber(os.getenv("HECATE_BENCH_ROWS")) or 200000
local ROUNDS, POINT_SECONDS = 5, 2

local function median(samples)
  table.sort(samples)
  return samples[(#samples + 1) // 2]
end

local function has(command)
  local ok = os.execute(command .. " --version >/dev/null 2>&1")
  return ok == true or ok == 0
end

local function wide(columns)
  local parts = {}
  for i = 1, columns do parts[i] = ("md5(g::text || '%d') AS c%d"):format(i, i) end
  return "SELECT " .. table.concat(parts, ", ") .. " FROM generate_series(1, %d) g"
end

local shapes = {
  { "narrow", "SELECT g::int4 AS a, (g * 2)::int4 AS b FROM generate_series(1, %d) g" },
  { "mixed", "SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g %% 2 = 0) AS flag,"
    .. " timestamptz '2024-02-29 13:14:15+00' + g * interval '1 second' AS at FROM generate_series(1, %d) g" },
  { "wide", wide(12) },
}

local libpq_psql, libpq_pgbench = has("psql"), has("pgbench")

-- The same statement through libpq (`psql -At`, text output to /dev/null): wall seconds of the whole run, median of the rounds.
local function psql_seconds(text)
  local samples = {}
  for i = 1, ROUNDS do
    local started = reactor.now()
    os.execute(("psql -At '%s' -c \"%s\" >/dev/null"):format(url, (text:gsub('"', '\\"'))))
    samples[i] = reactor.now() - started
  end
  return median(samples)
end

reactor.run(function()
  local connection <close> = postgresql.connect(url)
  print(("# server %s, %d rows per large result set"):format(connection:server_version(), ROWS))

  for _, shape in ipairs(shapes) do
    local name, text = shape[1], shape[2]:format(ROWS)
    connection:query(text) -- warm up
    local wall, cpu = {}, {}
    for i = 1, ROUNDS do
      collectgarbage()
      local started, cpu_started = reactor.now(), os.clock()
      local result = connection:query(text)
      cpu[i], wall[i] = os.clock() - cpu_started, reactor.now() - started
      assert(result:count() == ROWS)
    end
    local seconds = median(wall)
    print(("bulk %s hecate %.0f rows/s"):format(name, ROWS / seconds))
    print(("bulk %s hecate client cpu %.0f ms"):format(name, median(cpu) * 1000))
    -- The server alone: the same rows aggregated on the server, nothing sent.
    local server = {}
    for i = 1, ROUNDS do
      local started = reactor.now()
      connection:query(("SELECT count(*) FROM (%s) s"):format(text))
      server[i] = reactor.now() - started
    end
    print(("bulk %s server only (count) %.0f ms"):format(name, median(server) * 1000))
    if libpq_psql then
      local libpq = psql_seconds(text)
      print(("bulk %s libpq psql -At %.0f rows/s"):format(name, ROWS / libpq))
      print(("bulk %s hecate over libpq %.2f x"):format(name, seconds / libpq))
    end
  end

  -- Round trip of a point query on one connection: Hecate (cached statement, prepared) and pgbench (simple, prepared).
  local function rate(step)
    step()
    local count, started = 0, reactor.now()
    repeat
      step()
      count = count + 1
    until reactor.now() - started >= POINT_SECONDS
    return count / (reactor.now() - started)
  end
  print(("point hecate cached %.0f queries/s"):format(rate(function() connection:query("SELECT 1 + 1") end)))
  local statement = connection:prepare("SELECT ?::int4 + 1")
  print(("point hecate prepared %.0f queries/s"):format(rate(function() statement:query({ 41 }) end)))
  statement:close()
  if libpq_pgbench then
    local script = os.tmpname()
    local file = assert(io.open(script, "w"))
    file:write("SELECT 1 + 1;\n")
    file:close()
    for _, mode in ipairs({ "simple", "prepared" }) do
      local pipe = assert(io.popen(("pgbench -n -M %s -c 1 -T %d -f %s '%s' 2>/dev/null"):format(mode, POINT_SECONDS, script, url)))
      local output = pipe:read("a")
      pipe:close()
      local tps = output:match("tps = ([%d%.]+)")
      if tps then print(("point libpq pgbench %s %.0f queries/s"):format(mode, tonumber(tps))) end
    end
    os.remove(script)
  end
end)
