-- OQ-193: the Lua driver against the libpq proof of concept, both inside the reactor, both yielding `sql.ResultSet`.
for _, n in ipairs({ "core", "reactor", "net", "sql", "query", "postgresql" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(n, n) .. package.path
end
package.cpath = "spikes/OQ-193/?.so;" .. package.cpath
local uv = require("luv")
local reactor = require("hecate.reactor")
local context = require("hecate.reactor.internal.context")
local sql = require("hecate.sql")
local postgresql = require("hecate.postgresql")
local codecs = require("hecate.postgresql.codecs")
local poc = require("libpq_poc")
local ROWS, ROUNDS = 200000, 5
local url = os.getenv("HECATE_POSTGRESQL_URL")

local function decoder_of(oid) return codecs.decoder(oid, 0) end

-- The wrapper a package would hold: one poll handle per connection, the calling coroutine suspended until the result is there.
local function open()
  local pg = poc.connect(url)
  local poll = uv.new_socket_poll(pg:socket())
  local function result()
    while not pg:ready() do
      context.suspend(function(wake)
        poll:start("r", function() poll:stop() wake() end)
        return function() poll:stop() end
      end, nil, "poc")
    end
    local names, oids, rows = pg:collect(sql.NULL, decoder_of)
    local columns = {}
    for i = 1, #names do columns[i] = { name = names[i], type = codecs.type_name(oids[i]) } end
    return sql.ResultSet({ columns = columns, rows = rows })
  end
  return {
    query = function(text) pg:send(text) return result() end,
    prepare = function(name, text) pg:prepare(name, text) end,
    prepared = function(name, value) pg:send_prepared(name, value) return result() end,
    close = function() poll:close() end,
  }
end

local function median(t) table.sort(t) return t[(#t + 1) // 2] end
local function wide()
  local p = {}
  for i = 1, 12 do p[i] = ("md5(g::text || '%d') AS c%d"):format(i, i) end
  return "SELECT " .. table.concat(p, ", ") .. " FROM generate_series(1, " .. ROWS .. ") g"
end
local series = " FROM generate_series(1, " .. ROWS .. ") g"
local shapes = {
  { "narrow", "SELECT g::int4 AS a, (g * 2)::int4 AS b" .. series },
  { "mixed", "SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g % 2 = 0) AS flag,"
    .. " timestamptz '2024-02-29 13:14:15+00' + g * interval '1 second' AS at" .. series },
  { "mixed_no_time", "SELECT g::int4 AS id, 'name-' || g AS name, (g / 3.0)::float8 AS score, (g % 2 = 0) AS flag" .. series },
  { "wide", wide() },
}

reactor.run(function()
  local lua <close> = postgresql.connect(url)
  local native = open()
  -- Same results from both, checked before measuring.
  for _, shape in ipairs(shapes) do
    local q = shape[2]:gsub(tostring(ROWS), "50")
    local a, b = lua:query(q), native.query(q)
    assert(a:count() == b:count())
    local next_b = b:rows()
    for row in a:rows() do
      local other = next_b()
      for i, column in ipairs(a:columns()) do
        assert(column.name == b:columns()[i].name and column.type == b:columns()[i].type)
        assert(row[i] == other[column.name] and math.type(row[i]) == math.type(other[i]), column.name)
      end
    end
  end
  print("results identical")
  for _, shape in ipairs(shapes) do
    local out = {}
    for _, side in ipairs({ { "lua", function(q) return lua:query(q) end }, { "libpq", native.query } }) do
      side[2](shape[2])
      local wall = {}
      for i = 1, ROUNDS do
        collectgarbage()
        local s = reactor.now()
        assert(side[2](shape[2]):count() == ROWS)
        wall[i] = reactor.now() - s
      end
      out[side[1]] = ROWS / median(wall)
    end
    print(("%-14s lua %8.0f rows/s   libpq %8.0f rows/s   %.1f x"):format(shape[1], out.lua, out.libpq, out.libpq / out.lua))
  end
  local statement = lua:prepare("SELECT ?::int4 + 1")
  native.prepare("p", "SELECT $1::int4 + 1")
  local points = {
    { "point simple", function() lua:query("SELECT 1 + 1") end, function() native.query("SELECT 1 + 1") end },
    { "point prepared", function() statement:query({ 41 }) end, function() native.prepared("p", "41") end },
  }
  for _, point in ipairs(points) do
    local rates = { {}, {} }
    for round = 1, ROUNDS do
      for side = 1, 2 do
        local n, s = 0, reactor.now()
        repeat point[side + 1]() n = n + 1 until reactor.now() - s >= 1
        rates[side][round] = n / (reactor.now() - s)
      end
    end
    local a, b = median(rates[1]), median(rates[2])
    print(("%-14s lua %8.0f q/s      libpq %8.0f q/s      %.1f x"):format(point[1], a, b, b / a))
  end
  native.close()
end)
