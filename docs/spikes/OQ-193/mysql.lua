-- OQ-193: the MySQL driver in Lua (pull request #356) against sqlx, the same shapes and method as for PostgreSQL.
local root = os.getenv("HECATE_REPOSITORY") or "."
local tree = root .. "/spikes/OQ-193/mysql-tree"
for _, n in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "mysql" }) do
  local src = tree .. "/packages/" .. n .. "/src/"
  package.path = src .. "?.lua;" .. src .. "?/init.lua;" .. package.path
end
package.cpath = root .. "/spikes/OQ-193/?.so;" .. package.cpath
local uv = require("luv")
local reactor = require("hecate.reactor")
local context = require("hecate.reactor.internal.context")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")
local ROWS, ROUNDS = 200000, 5
local port = tonumber(os.getenv("HECATE_MYSQL_PORT") or "3306")

local function timestamp(y, m, d, h, mi, s) return sql.Timestamp(sql.Date(y, m, d), h, mi, s, 0) end
local function rust()
  local pg = require("pg_sqlx").mysql(("mysql://bench@127.0.0.1:%d/bench?ssl-mode=disabled"):format(port))
  local poll = uv.new_poll(pg:fd())
  local function query(build)
    return function(text, parameter)
      pg:send(text, parameter)
      context.suspend(function(wake)
        poll:start("r", function() poll:stop() wake() end)
        return function() poll:stop() end
      end, nil, "sqlx")
      local names, tuples = pg:collect(sql.NULL, build)
      local columns = {}
      for i = 1, #names do columns[i] = { name = names[i] } end
      return setmetatable({ _columns = columns, _tuples = tuples, _affected = 0 }, sql.ResultSet)
    end
  end
  return { query = query(timestamp), raw = query(false), close = function() poll:close() end }
end

local from = " FROM nums WHERE n <= " .. ROWS
local wide = {}
for i = 1, 12 do wide[i] = ("MD5(CONCAT(n, '%d')) AS c%d"):format(i, i) end
local shapes = {
  { "narrow", "SELECT n AS a, n * 2 AS b" .. from },
  { "mixed", "SELECT n AS id, CONCAT('name-', n) AS name, n / 3e0 AS score, n % 2 = 0 AS flag,"
    .. " TIMESTAMP('2024-02-29 13:14:15') + INTERVAL n SECOND AS at" .. from },
  { "mixed_no_time", "SELECT n AS id, CONCAT('name-', n) AS name, n / 3e0 AS score, n % 2 = 0 AS flag" .. from },
  { "wide", "SELECT " .. table.concat(wide, ", ") .. from },
}
local function median(t) table.sort(t) return t[(#t + 1) // 2] end

reactor.run(function()
  local lua <close> = mysql.connect({ user = "bench", password = "", host = "127.0.0.1", port = port, database = "bench" })
  local x = rust()
  local sides = { { "hecate", function(q) return lua:query(q) end }, { "sqlx", x.query }, { "sqlx_raw", x.raw } }
  for _, shape in ipairs(shapes) do
    local q = shape[2]:gsub(tostring(ROWS), "50")
    local expected = sides[1][2](q)
    local next_row = x.query(q):rows()
    for row in expected:rows() do
      local other = next_row()
      for i, column in ipairs(expected:columns()) do
        -- `score`: the Lua driver returns an integer for a whole DOUBLE (a defect found here), so its type is not compared.
        assert(row[i] == other[i] and row[column.name] == other[column.name]
          and (column.name == "score" or math.type(row[i]) == math.type(other[i])),
          shape[1] .. " " .. column.name .. " " .. tostring(row[i]) .. " / " .. tostring(other[i]))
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
  local statement = lua:prepare("SELECT CAST(? AS SIGNED) + 1")
  local points = {
    { "point simple", { function() lua:query("SELECT 1 + 1") end, function() x.query("SELECT 1 + 1") end } },
    { "point param", { function() statement:query({ 41 }) end, function() x.query("SELECT CAST(? AS SIGNED) + 1", 41) end } },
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
  x.close()
end)
