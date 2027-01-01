-- Server of the database scenarios (`db-single`, `db-multiple`, `db-updates`): a `kernel.Application` over
-- `hecate.postgresql`, `sql.Pool` and, by default, the ORM. The table holds 10 000 rows (id, randomnumber), the shape
-- of the TechEmpower "World" tests. Server argument: `orm` (default) or `driver`, which runs the same statements on a
-- pooled connection without the ORM, so that the two can be told apart.
-- Needs HECATE_POSTGRESQL_URL and the native modules of `json`, `http` and `postgresql`; without them the server
-- prints `skipped <reason>`. HECATE_BENCH_POOL_SIZE sets the size of the pool (default 16).
global <const> io, os, arg, print, require, tonumber, dofile, ipairs, pcall, math, table

local ROWS <const> = 10000

---@param route "single"|"multiple"|"updates"
return function(route)
  dofile("benchmarks/lib/setup.lua")({ "core", "reactor", "net", "json", "log", "http", "router", "schema",
    "container", "config", "openapi", "kernel", "sql", "query", "postgresql", "orm" })

  local url = os.getenv("HECATE_POSTGRESQL_URL")
  if not url then
    print("skipped set HECATE_POSTGRESQL_URL to measure against a real server")
    return
  end
  for _, native in ipairs({ { "hecate.json", "json" }, { "hecate.http.native", "http" },
    { "hecate.postgresql.native", "postgresql" } }) do
    if not pcall(require, native[1]) then
      print(("skipped the native module of %s is not built (lua tools/run.lua build-native %s)"):format(native[2], native[2]))
      return
    end
  end

  local core = require("hecate.core")
  local reactor = require("hecate.reactor")
  local schema = require("hecate.schema")
  local kernel = require("hecate.kernel")
  local log = require("hecate.log")
  local sql = require("hecate.sql")
  local orm = require("hecate.orm")
  local postgresql = require("hecate.postgresql")

  local mode = arg[2] or "orm"

  local World = core.class("World", nil, { implements = { orm.Entity } })
  function World.entity()
    return orm.entity({
      relation = "hecate_bench_world",
      key = { "id" },
      attributes = { id = schema.integer(), randomnumber = schema.integer() },
    })
  end
  core.finalise(World)

  -- nothing is written per statement or per request: the first output line stays `listening`
  local silent = log.Logger({ sinks = {} })
  ---@type any  defaults of the driver: the rest of the options comes from the URL
  local defaults = { logger = silent }
  local pool = sql.Pool({
    driver = postgresql.Driver(defaults) --[[@as hecate.sql.Driver]],
    url = url,
    max_size = tonumber(os.getenv("HECATE_BENCH_POOL_SIZE")) or 16,
  })

  local SELECT <const> = "SELECT id, randomnumber FROM hecate_bench_world WHERE id = $1"
  local UPDATE <const> = "UPDATE hecate_bench_world SET randomnumber = $1 WHERE id = $2"

  local function random_row() return math.random(1, ROWS) end

  -- `count` identifiers in ascending order, so that concurrent updates lock the rows in one order
  local function identifiers(count)
    local ids = {}
    for i = 1, count do ids[i] = random_row() end
    table.sort(ids)
    return ids
  end

  local function read(ids, change)
    local worlds = {}
    if mode == "driver" then
      ---@param connection hecate.postgresql.Connection
      pool:with(function(connection)
        for i, id in ipairs(ids) do
          for tuple in connection:query(SELECT, { id }):rows() do
            worlds[i] = { id = tuple.id, randomnumber = tuple.randomnumber }
          end
        end
        if change then
          connection:transaction(function()
            for _, world in ipairs(worlds) do
              world.randomnumber = random_row()
              connection:execute(UPDATE, { world.randomnumber, world.id })
            end
          end)
        end
      end)
    else
      local uow <close> = orm.UnitOfWork(pool, { n_plus_one = false })
      local repository = uow:repository(World)
      for i, id in ipairs(ids) do worlds[i] = repository:find(id) end
      if change then
        for _, world in ipairs(worlds) do world.randomnumber = random_row() end
        uow:commit()
      end
    end
    return worlds
  end

  local world = schema.object({ id = schema.integer(), randomnumber = schema.integer() })
  local count = schema.default(schema.integer({ minimum = 1, maximum = 500 }), 20)
  local routes = kernel.routes("benchmark")
  if route == "single" then
    routes:get("/db", {
      name = "db",
      summary = "One row",
      responses = { [200] = world },
      action = function() return read({ random_row() })[1] end,
    })
  else
    routes:get("/" .. (route == "multiple" and "queries" or "updates"), {
      name = route,
      summary = "Several rows",
      parameters = { query = { queries = count } },
      responses = { [200] = schema.array(world) },
      action = function(request)
        return read(identifiers(request.parameters.query.queries), route == "updates")
      end,
    })
  end

  local app = kernel.Application({ routes = { routes }, logger = silent, signals = false,
    validate_responses = false, server = { host = "127.0.0.1", port = tonumber(arg[1]) or 0, backlog = 4096 } })

  reactor.run(function()
    ---@param connection hecate.postgresql.Connection
    pool:with(function(connection)
      connection:execute("CREATE TABLE IF NOT EXISTS hecate_bench_world"
        .. " (id integer PRIMARY KEY, randomnumber integer NOT NULL)")
      connection:execute("INSERT INTO hecate_bench_world SELECT g, 1 + floor(random() * 10000)::integer"
        .. " FROM generate_series(1, 10000) g ON CONFLICT (id) DO NOTHING")
    end)
    local serving = reactor.fork(function() app:serve() end)
    while app:local_address() == nil do reactor.sleep(0.005) end
    print("listening " .. app:local_address().port)
    io.stdout:flush()
    reactor.join(serving)
  end)
end
