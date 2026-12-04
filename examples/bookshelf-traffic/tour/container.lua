-- The services of the bookshelf: lifetimes, injection, a fake in a test, and
-- the mistakes the container finds at boot. Run it from the project
-- directory: `hecate run tour/container.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local container = require("hecate.container")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- Two fakes: a clock that always says the same time, and a lookup service
-- that knows one book. They stand in for the real services in a test.
local fixed_clock = { now = function() return 1700000000 end }
local fake_enrichment = {
  lookup = function(_, isbn)
    if isbn == "9780441172719" then return { pages = 412, subjects = { "ecology" } } end
    return nil, "unknown"
  end,
}

reactor.run(function()
  local client, application = test.boot(bookshelf.options(), {
    { key = "clock", value = fixed_clock },
    { key = "enrichment", value = fake_enrichment },
  })
  local services = assert(application.container)
  local bearer = { Authorization = "Bearer s3cret" }
  client:post("/authors", { json = { name = "Frank Herbert" }, fields = bearer })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    fields = bearer,
  })

  -- A singleton is one object for the whole application.
  print(services:resolve("enrichment") == services:resolve("enrichment"))
  -- Prints: true

  -- The action of `GET /books/{id}/details` resolves what it needs from the
  -- scope of its request, here with the fakes.
  local details = client:get("/books/1/details")
  print(details.status, pretty(details:read_json()))
  -- Prints: 200	{
  --   "book": {
  --     "author_id": 1,
  --     "id": 1,
  --     "isbn": "9780441172719",
  --     "title": "Dune"
  --   },
  --   "pages": 412,
  --   "subjects": [
  --     "ecology"
  --   ]
  -- }

  -- A request that never asks for the audit creates none: it is built on
  -- first use.
  client:get("/books/9/details")

  -- The request left one audit when its scope closed, at the time of the
  -- fake clock.
  for _, audit in ipairs(services:resolve("audit_trail")) do
    print(audit.at, json.encode(audit.notes))
    -- Prints: 1700000000	["details of book 1"]
  end

  -- A scoped service is one object per service scope. The kernel opens one
  -- scope for each request and closes it when the request ends.
  do
    local request <close> = services:open_scope()
    local other <close> = services:open_scope()
    print(request:resolve("audit") == request:resolve("audit"))
    -- Prints: true
    print(request:resolve("audit") == other:resolve("audit"))
    -- Prints: false
  end
end)

-- The container finds the mistakes of a composition at boot, all at once.
local broken = container.Container()
local function service() return {} end
broken:bind("exporter", service, { lifetime = "singleton", requires = { "report" } })
broken:bind("report", service, { lifetime = "singleton", requires = { "exporter" } })
broken:bind("cache", service, { lifetime = "singleton", requires = { "audit" } })
broken:bind("audit", service, { lifetime = "scoped" })
broken:bind("mailer", service, { lifetime = "singleton", requires = { "smtp" } })
local ok, graph = pcall(function() broken:validate() end)
---@cast graph hecate.container.GraphError
print(ok, #graph.context.problems)
-- Prints: false	3
for _, problem in ipairs(graph.context.problems) do
  print(problem.code, problem.context.path and table.concat(problem.context.path, " -> "))
  -- Prints: hecate.container.CycleError	exporter -> report -> exporter
  -- hecate.container.LifetimeError	cache -> audit
  -- hecate.container.MissingBindingError	mailer -> smtp
end
