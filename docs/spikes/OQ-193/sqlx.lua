-- OQ-193: sqlx against the tokio-postgres module, the driver in Lua and libpq with rows in C, in one session (PostgreSQL).
local root = os.getenv("HECATE_REPOSITORY") or "."
for _, n in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "postgresql" }) do
  local tree = root .. "/packages/" .. n .. "/src/"
  package.path = tree .. "?.lua;" .. tree .. "?/init.lua;" .. package.path
end
package.cpath = root .. "/spikes/OQ-193/?.so;" .. package.cpath
local uv = require("luv")
local reactor = require("hecate.reactor")
local context = require("hecate.reactor.internal.context")
local sql = require("hecate.sql")
local postgresql = require("hecate.postgresql")
local codecs = require("hecate.postgresql.codecs")
local ROWS, ROUNDS = 200000, 5
local url = os.getenv("HECATE_POSTGRESQL_URL")

local function result_set(names, tuples)
  local columns = {}
  for i = 1, #names do columns[i] = { name = names[i] } end
  return setmetatable({ _columns = columns, _tuples = tuples, _affected = 0 }, sql.ResultSet)
end
local function timestamp(y, m, d, h, mi, s) return sql.Timestamp(sql.Date(y, m, d), h, mi, s, 0) end

local function await(poll)
  context.suspend(function(wake)
    poll:start("r", function() poll:stop() wake() end)
    return function() poll:stop() end
  end, nil, "poc")
end

-- A Rust module (`send`, then one byte, then `collect`).
local function rust(pg)
  local poll = uv.new_poll(pg:fd())
  local function query(build)
    return function(text, parameter)
      pg:send(text, parameter)
      await(poll)
      return result_set(pg:collect(sql.NULL, build))
    end
  end
  return { query = query(timestamp), raw = query(false), close = function() poll:close() end }
end

local function libpq()
  local pg = require("libpq_poc").connect(url)
  local poll = uv.new_socket_poll(pg:socket())
  local TEXT = { [25] = true }
  local function decoders(oid) return not TEXT[oid] and codecs.decoder(oid, 0) end
  return {
    query = function(text)
      pg:send(text)
      while not pg:ready() do await(poll) end
      local names, _, tuples = pg:collect_tuples(sql.NULL, decoders)
      return result_set(names, tuples)
    end,
    close = function() poll:close() end,
  }
end

local series = " FROM generate_series(1, " .. ROWS .. ") g"
local wide = {}
for i = 1, 12 do wide[i] = ("md5(g::text || '%d') AS c%d"):format(i, i) end
local shapes = {
  { "narrow", "SELECT g::int4 AS a, (g * 2)::int4 AS b" .. series },
  { "mixed", "SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g % 2 = 0) AS flag,"
    .. " timestamptz '2024-02-29 13:14:15+00' + g * interval '1 second' AS at" .. series },
  { "mixed_no_time", "SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g % 2 = 0) AS flag" .. series },
  { "wide", "SELECT " .. table.concat(wide, ", ") .. series },
}
local function median(t) table.sort(t) return t[(#t + 1) // 2] end

reactor.run(function()
  local lua <close> = postgresql.connect(url)
  local user, host, port, database = url:match("^postgresql://([^@]+)@([^:]+):(%d+)/(.+)$")
  local tokio = rust(require("pg_rs").connect(("user=%s host=%s port=%s dbname=%s"):format(user, host, port, database)))
  local x = rust(require("pg_sqlx").postgres(url .. "?sslmode=disable"))
  local c = libpq()
  local sides = {
    { "hecate", function(q) return lua:query(q) end }, { "tokio", tokio.query }, { "sqlx", x.query }, { "c_tuples", c.query },
    { "tokio_raw", tokio.raw }, { "sqlx_raw", x.raw },
  }
  for _, shape in ipairs(shapes) do
    local q = shape[2]:gsub(tostring(ROWS), "50")
    local expected = sides[1][2](q)
    for s = 2, 4 do
      local next_row = sides[s][2](q):rows()
      for row in expected:rows() do
        local other = next_row()
        for i, column in ipairs(expected:columns()) do
          assert(row[i] == other[i] and row[column.name] == other[column.name] and math.type(row[i]) == math.type(other[i]),
            sides[s][1] .. " " .. column.name)
        end
      end
    end
  end
  print("results identical")
  for _, shape in ipairs(shapes) do
    local out = { ("%-14s"):format(shape[1]) }
    for _, side in ipairs(sides) do
      side[2](shape[2])
      local wall = {}
      for i = 1, ROUNDS do
        collectgarbage()
        local s = reactor.now()
        assert(side[2](shape[2]):count() == ROWS)
        wall[i] = reactor.now() - s
      end
      out[#out + 1] = ("%s %8.0f"):format(side[1], ROWS / median(wall))
    end
    print(table.concat(out, "  "))
  end
  local statement = lua:prepare("SELECT ?::int4 + 1")
  local points = {
    { "point simple", { function() lua:query("SELECT 1 + 1") end, function() tokio.query("SELECT 1 + 1") end,
      function() x.query("SELECT 1 + 1") end, function() c.query("SELECT 1 + 1") end } },
    { "point param", { function() statement:query({ 41 }) end, function() tokio.query("SELECT $1::int4 + 1", 41) end,
      function() x.query("SELECT $1::int4 + 1", 41) end } },
  }
  for _, point in ipairs(points) do
    local out = { ("%-14s"):format(point[1]) }
    for s, step in ipairs(point[2]) do
      local rates = {}
      for round = 1, ROUNDS do
        local n, start = 0, reactor.now()
        repeat step() n = n + 1 until reactor.now() - start >= 1
        rates[round] = n / (reactor.now() - start)
      end
      out[#out + 1] = ("%s %8.0f"):format(sides[s][1], median(rates))
    end
    print(table.concat(out, "  "))
  end
  tokio.close() x.close() c.close()
end)
