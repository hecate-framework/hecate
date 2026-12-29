-- OQ-193: the driver with its rows decoded by a Rust module (networking and protocol unchanged, in Lua on `hecate.net`).
local accel = "spikes/OQ-193/accel/packages/postgresql/src/"
for _, n in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query" }) do
  package.path = ("packages/%s/src/?.lua;packages/%s/src/?/init.lua;"):format(n, n) .. package.path
end
package.path = accel .. "?.lua;" .. accel .. "?/init.lua;" .. package.path
package.cpath = "spikes/OQ-193/?.so;" .. package.cpath
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")
local codecs = require("hecate.postgresql.codecs")
require("pg_rows") -- fail at once if the module is missing
local ROWS, ROUNDS = 200000, 5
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
local raw = function() return false end
local sides = { { "hecate" }, { "rust_rows", "rows" }, { "rust_tuples", "tuples" }, { "rust_tuples_raw", "tuples", raw } }
local function use(side) codecs.accel, codecs.accel_decoder_of = side[2], side[3] end
local function median(t) table.sort(t) return t[(#t + 1) // 2] end

reactor.run(function()
  local c <close> = postgresql.connect(os.getenv("HECATE_POSTGRESQL_URL"))
  for _, shape in ipairs(shapes) do
    local q = shape[2]:gsub(tostring(ROWS), "50")
    use(sides[1])
    local expected = c:query(q)
    for s = 2, 3 do
      use(sides[s])
      local next_row = c:query(q):rows()
      for row in expected:rows() do
        local other = next_row()
        for i, column in ipairs(expected:columns()) do
          assert(row[i] == other[i] and row[column.name] == other[column.name] and math.type(row[i]) == math.type(other[i]), column.name)
        end
      end
    end
  end
  print("results identical")
  for _, shape in ipairs(shapes) do
    local out = { ("%-14s"):format(shape[1]) }
    for _, side in ipairs(sides) do
      use(side)
      c:query(shape[2])
      local wall = {}
      for i = 1, ROUNDS do
        collectgarbage()
        local s = reactor.now()
        assert(c:query(shape[2]):count() == ROWS)
        wall[i] = reactor.now() - s
      end
      out[#out + 1] = ("%s %8.0f"):format(side[1], ROWS / median(wall))
    end
    print(table.concat(out, "  "))
  end
  local statement = c:prepare("SELECT ?::int4 + 1")
  local points = { { "point simple", function() c:query("SELECT 1 + 1") end }, { "point param", function() statement:query({ 41 }) end } }
  for _, point in ipairs(points) do
    local out = { ("%-14s"):format(point[1]) }
    for s = 1, 3 do
      use(sides[s])
      local rates = {}
      for round = 1, ROUNDS do
        local n, start = 0, reactor.now()
        repeat point[2]() n = n + 1 until reactor.now() - start >= 1
        rates[round] = n / (reactor.now() - start)
      end
      out[#out + 1] = ("%s %8.0f"):format(sides[s][1], median(rates))
    end
    print(table.concat(out, "  "))
  end
end)
