-- OQ-193: the Lua driver against the libpq proof of concept and two existing rocks, pgmoon (pure Lua, run on `hecate.net`) and
-- LuaSQL-postgres (C binding of libpq, blocking), all yielding `sql.ResultSet`; also a libpq module that builds the finished
-- tuples in C as pdo_pgsql does (`c_tuples`), and a Rust module over tokio-postgres (`rust`, built with
-- `cargo build --release` in the `rust/` directory, then `cp rust/target/release/libpg_rs.so pg_rs.so`). The `_raw` sides
-- build no date objects (the server's text, or an integer of microseconds in Rust). `HECATE_ROOT` measures another tree. The rocks are installed in the spike tree:
--   luarocks install --tree spikes/OQ-193/third-party pgmoon 1.18.0-1
--   luarocks install --tree spikes/OQ-193/third-party luasql-postgres 2.8.0-1 PGSQL_INCDIR=/usr/include/postgresql
for _, n in ipairs({ "core", "reactor", "json", "log", "net", "sql", "query", "postgresql" }) do
  local tree = (os.getenv("HECATE_ROOT") or ".") .. "/packages/%s/src/"
  package.path = (tree .. "?.lua;" .. tree .. "?/init.lua;"):format(n, n) .. package.path
end
local rocks = "spikes/OQ-193/third-party"
package.path = rocks .. "/share/lua/5.5/?.lua;" .. rocks .. "/share/lua/5.5/?/init.lua;" .. package.path
package.cpath = "spikes/OQ-193/?.so;" .. rocks .. "/lib/lua/5.5/?.so;" .. package.cpath
local uv = require("luv")
local reactor = require("hecate.reactor")
local context = require("hecate.reactor.internal.context")
local sql = require("hecate.sql")
local postgresql = require("hecate.postgresql")
local codecs = require("hecate.postgresql.codecs")
local poc = require("libpq_poc")
local ROWS, ROUNDS = 200000, 5
local url = os.getenv("HECATE_POSTGRESQL_URL")

local function decoder_of(oid)
  if codecs.decoder then return codecs.decoder(oid, 0) end -- absent from the unoptimised driver
  return function(d) return codecs.decode(oid, 0, d) end
end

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
  local TEXT = { [18] = true, [19] = true, [25] = true, [114] = true, [1042] = true, [1043] = true, [3802] = true }
  local function tuples(decoders)
    return function(text)
      pg:send(text)
      while not pg:ready() do
        context.suspend(function(wake)
          poll:start("r", function() poll:stop() wake() end)
          return function() poll:stop() end
        end, nil, "poc")
      end
      local names, oids, rows = pg:collect_tuples(sql.NULL, decoders)
      local columns = {}
      for i = 1, #names do columns[i] = { name = names[i], type = codecs.type_name(oids[i]) } end
      return setmetatable({ _columns = columns, _tuples = rows, _affected = 0 }, sql.ResultSet)
    end
  end
  return {
    tuples = tuples(function(oid) return not TEXT[oid] and decoder_of(oid) end),
    tuples_raw = tuples(function() return false end),
    query = function(text) pg:send(text) return result() end,
    prepare = function(name, text) pg:prepare(name, text) end,
    prepared = function(name, value) pg:send_prepared(name, value) return result() end,
    close = function() poll:close() end,
  }
end

-- pgmoon over `hecate.net`: its socket object replaced, so that it suspends the coroutine like the driver of Hecate.
local net = require("hecate.net")
local function hecate_socket()
  local stream, reader
  return {
    connect = function(_, host, port) stream = net.connect(host, tonumber(port)) reader = net.BufferedReader(stream) return true end,
    send = function(_, ...)
      local data = require("pgmoon.util").flatten(...)
      stream:write(data)
      return #data
    end,
    receive = function(_, count) return reader:read_exact(count) end,
    settimeout = function() end,
    getreusedtimes = function() return 0 end,
    close = function() stream:close() return true end,
  }
end
package.loaded["pgmoon.socket"] = { new = function() return hecate_socket(), "hecate" end }

local function result_of(names, rows)
  local columns = {}
  for i = 1, #names do columns[i] = { name = names[i] } end
  return sql.ResultSet({ columns = columns, rows = rows })
end

local function open_pgmoon()
  local user, host, port, database = url:match("^postgresql://([^@]+)@([^:]+):(%d+)/(.+)$")
  local db = require("pgmoon").Postgres({ user = user, host = host, port = port, database = database })
  assert(db:connect())
  -- The types pgmoon leaves as text or turns into the wrong Lua type, made to match Hecate's mapping.
  db:set_type_deserializer(1184, "timestamptz", function(_, v) return sql.Timestamp.parse(v) end)
  db:set_type_deserializer(701, "float8", function(_, v) return tonumber(v) + 0.0 end)
  local function result(rows, err)
    assert(rows, err)
    return result_of(rows.fields, rows)
  end
  return {
    query = function(text) return result(db:query_array(text)) end,
    with_parameter = function(value) return result(db:query_array("SELECT $1::int4 + 1", value)) end,
    close = function() db:disconnect() end,
  }
end

local function open_luasql()
  local environment = require("luasql.postgres").postgres()
  local connection = assert(environment:connect(url))
  local convert = {
    int4 = math.tointeger and function(v) return math.tointeger(tonumber(v)) end,
    float8 = function(v) return tonumber(v) + 0.0 end,
    bool = function(v) return v == "t" end,
    timestamptz = sql.Timestamp.parse,
  }
  local function query(text)
    local cursor = assert(connection:execute(text))
    local names, types, rows = cursor:getcolnames(), cursor:getcoltypes(), {}
    local converters = {}
    for i = 1, #types do converters[i] = convert[types[i]] end
    while true do
      local row = cursor:fetch({}, "n")
      if not row then break end
      for i = 1, #names do
        local f = converters[i]
        if f then row[i] = f(row[i]) end
      end
      rows[#rows + 1] = row
    end
    cursor:close()
    return result_of(names, rows)
  end
  return { query = query, close = function() connection:close() environment:close() end }
end

-- tokio-postgres: the query runs on a Rust thread, which writes one byte when the rows are there.
local pg_rs = require("pg_rs")
local function open_rust()
  local user, host, port, database = url:match("^postgresql://([^@]+)@([^:]+):(%d+)/(.+)$")
  local pg = pg_rs.connect(("user=%s host=%s port=%s dbname=%s"):format(user, host, port, database))
  local poll = uv.new_poll(pg:fd())
  local function timestamp(y, m, d, h, mi, s) return sql.Timestamp(sql.Date(y, m, d), h, mi, s, 0) end
  local function query(build)
    return function(text, parameter)
      pg:send(text, parameter)
      context.suspend(function(wake)
        poll:start("r", function() poll:stop() wake() end)
        return function() poll:stop() end
      end, nil, "rust")
      local names, tuples = pg:collect(sql.NULL, build)
      local columns = {}
      for i = 1, #names do columns[i] = { name = names[i] } end
      return setmetatable({ _columns = columns, _tuples = tuples, _affected = 0 }, sql.ResultSet)
    end
  end
  return { query = query(timestamp), raw = query(false), close = function() poll:close() end }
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
  local moon, luasql = open_pgmoon(), open_luasql()
  local sides = {
    { "hecate", function(q) return lua:query(q) end },
    { "pgmoon", moon.query },
    { "luasql", luasql.query },
    { "wrapper", native.query },
    { "c_tuples", native.tuples },
    { "rust", nil },
    { "c_tuples_raw", native.tuples_raw, raw = true },
    { "rust_raw", nil, raw = true },
  }
  local rust = open_rust()
  sides[6][2], sides[8][2] = rust.query, rust.raw
  for _, shape in ipairs(shapes) do
    local q = shape[2]:gsub(tostring(ROWS), "50")
    local expected = sides[1][2](q)
    for s = 2, 6 do
      local got = sides[s][2](q)
      assert(got:count() == expected:count(), sides[s][1])
      local next_row = got:rows()
      for row in expected:rows() do
        local other = next_row()
        for i, column in ipairs(expected:columns()) do
          local value = other[column.name]
          assert(row[i] == value and math.type(row[i]) == math.type(value), sides[s][1] .. " " .. column.name)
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
      out[#out + 1] = ("%s %8.0f rows/s"):format(side[1], ROWS / median(wall))
    end
    print(table.concat(out, "  "))
  end
  local statement = lua:prepare("SELECT ?::int4 + 1")
  native.prepare("p", "SELECT $1::int4 + 1")
  local points = {
    { "point simple", {
      function() lua:query("SELECT 1 + 1") end, function() moon.query("SELECT 1 + 1") end,
      function() luasql.query("SELECT 1 + 1") end, function() native.query("SELECT 1 + 1") end,
      function() native.tuples("SELECT 1 + 1") end, function() rust.query("SELECT 1 + 1") end, false, false } },
    -- pgmoon and LuaSQL keep no prepared statement: pgmoon parses at each call, LuaSQL has no parameters at all.
    { "point param", {
      function() statement:query({ 41 }) end, function() moon.with_parameter(41) end, false,
      function() native.prepared("p", "41") end, false, function() rust.query("SELECT $1::int4 + 1", 41) end, false, false } },
  }
  for _, point in ipairs(points) do
    local rates = { {}, {}, {}, {}, {}, {}, {}, {} }
    for round = 1, ROUNDS do
      for side = 1, #sides do
        local step = point[2][side]
        if step then
          local n, s = 0, reactor.now()
          repeat step() n = n + 1 until reactor.now() - s >= 1
          rates[side][round] = n / (reactor.now() - s)
        end
      end
    end
    local out = { ("%-14s"):format(point[1]) }
    for side = 1, #sides do
      out[#out + 1] = point[2][side] and ("%s %8.0f q/s"):format(sides[side][1], median(rates[side])) or (sides[side][1] .. " n/a")
    end
    print(table.concat(out, "  "))
  end
  moon.close()
  rust.close()
  luasql.close()
  native.close()
end)
