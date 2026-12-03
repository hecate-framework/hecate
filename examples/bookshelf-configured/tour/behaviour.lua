-- The same application, configured two ways. Run it from the project
-- directory: `hecate run tour/behaviour.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is the subject of the next page: keep the records of this tour
-- in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the application on the `test` environment, with some variables of
--- the environment replaced, and a client on it.
local function boot(variables)
  variables.HECATE_ENV = "test"
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  local options = bookshelf.options({ configuration = configuration, logger = quiet })
  return test.boot(options)
end

--- Adds two books, then asks for the list without a `limit`.
local function list_two(client)
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  client:post("/books", {
    json = { title = "Dune Messiah", isbn = "9780441172696", author_id = 1 },
  })
  return client:get("/books"):read_json()
end

reactor.run(function()
  -- The defaults: the name of the shelf and a `limit` of 20.
  local client = boot({})
  print(json.encode(client:get("/health"):read_json(), { canonical = true }))
  -- Prints: {"shelf":"Bookshelf","status":"ok"}
  print(#list_two(client))
  -- Prints: 2

  -- The same code, with two settings changed by variables of the
  -- environment: nothing in the source changed.
  local other = boot({
    HECATE_SHELF__NAME = "Town library",
    HECATE_SHELF__DEFAULT_LIMIT = "1",
  })
  print(json.encode(other:get("/health"):read_json(), { canonical = true }))
  -- Prints: {"shelf":"Town library","status":"ok"}
  print(#list_two(other))
  -- Prints: 1

  -- The client can still ask for more: `limit` is only a default.
  print(#other:get("/books?limit=2"):read_json())
  -- Prints: 2
end)
