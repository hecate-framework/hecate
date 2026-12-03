-- How the bookshelf is put together: feature modules, controllers, services
-- and the order in which they start. Run it from the project directory:
-- `hecate run tour/structure.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")
local bookshelf = require("bookshelf")
local statistics = require("bookshelf.statistics")

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

reactor.run(function()
  local client, app = test.boot(bookshelf.options({ logger = quiet }))

  -- The route table that `boot` built, in the order of the modules. The
  -- catalogue starts before the statistics, which require it, although the
  -- application lists the statistics first.
  for _, entry in ipairs(app.entries) do
    print(entry.method, entry.path, entry.name, entry.origin)
    -- Prints: GET	/authors	authors.list	controller AuthorsController
    -- POST	/authors	authors.create	controller AuthorsController
    -- GET	/books	books.list	controller BooksController
    -- GET	/books/{id}	books.show	controller BooksController
    -- POST	/books	books.create	controller BooksController
    -- GET	/statistics	statistics.show	controller StatisticsController
    -- GET	/health	health.check	route module health
  end

  -- Three features, one shelf. The books controller and the statistics
  -- service receive the same catalogue from the container.
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/authors", { json = { name = "Jane Austen" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(json.encode(client:get("/statistics"):read_json(), { pretty = true, canonical = true }))
  -- Prints: {
  --   "authors": 2,
  --   "books": 1,
  --   "per_author": [
  --     {
  --       "author_id": 1,
  --       "books": 1,
  --       "name": "Frank Herbert"
  --     },
  --     {
  --       "author_id": 2,
  --       "books": 0,
  --       "name": "Jane Austen"
  --     }
  --   ]
  -- }

  -- The singleton is one object for the whole process.
  local shelf = app.container:resolve("catalogue")
  print(shelf == app.container:resolve("catalogue"), shelf:authors()[2].name)
  -- Prints: true	Jane Austen

  -- A test replaces a service by its binding name; no controller changes.
  local fake = {
    find_book = function() return hecate.problem.Gone({ detail = "Withdrawn." }) end,
  }
  local faked = test.boot(bookshelf.options({ logger = quiet }), {
    { key = "catalogue", value = fake },
  })
  local gone = faked:get("/books/1")
  print(gone.status, gone:read_json().detail)
  -- Prints: 410	Withdrawn.
end)

-- A module that needs another one: the application refuses to boot without
-- it, and says which. Nothing waits for the first request.
local alone = hecate.Application({ modules = { statistics } })
local _, missing = pcall(alone.boot --[[@as function]], alone)
print(core.name(getmetatable(missing)), missing.context.reason, missing.context.module)
-- Prints: ModuleError	missing_dependency	statistics

-- A controller that names a service nobody bound is refused at boot too.
local Orphan = core.class("Orphan", hecate.Controller)
Orphan.dependencies = { clock = "clock" }
hecate.Controller.route(Orphan, {
  method = "GET", path = "/orphan", name = "orphan.show", action = "show",
})
function Orphan:show() return {} end
core.finalise(Orphan)

local broken = hecate.Application({ routes = { Orphan } })
local _, unbound = pcall(broken.boot --[[@as function]], broken)
print(unbound.context.reason, unbound.context.field)
-- Prints: unknown_dependency	dependencies.clock
