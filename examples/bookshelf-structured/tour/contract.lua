-- The contract of the bookshelf: export it and serve it. Run it from the
-- project directory: `hecate run tour/contract.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the bookshelf on an environment, with the `openapi` option.
local function boot(environment)
  local variables = { HECATE_ENV = environment, HECATE_DATABASE__PASSWORD = "x" }
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  return test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
end

reactor.run(function()
  -- Export: the document of the booted application, as JSON text.
  local _, app = boot("development")
  local contract = json.decode(app:contract())
  print(contract.openapi, contract.info.title, contract.info.version)
  -- Prints: 3.1.0	bookshelf	0.1.0

  local operations = {}
  for path, item in pairs(contract.paths) do
    for method, operation in pairs(item) do
      operations[#operations + 1] = ("%s %s  %s"):format(method:upper(), path, operation.operationId)
    end
  end
  table.sort(operations)
  print(table.concat(operations, "\n"))
  -- Prints: GET /authors  authors.list
  -- GET /books  books.list
  -- GET /books/{id}  books.show
  -- GET /health  health.check
  -- GET /statistics  statistics.show
  -- POST /authors  authors.create
  -- POST /books  books.create

  -- What a client reads about one operation: what it must send, what it may
  -- get back, and under which tag it is listed.
  local create = contract.paths["/books"].post
  local body = create.requestBody.content["application/json"].schema
  print(table.concat(body.required, " "), create.tags[1])
  -- Prints: author_id isbn title	books
  local statuses = {}
  for status in pairs(create.responses) do statuses[#statuses + 1] = status end
  table.sort(statuses)
  print(table.concat(statuses, " "))
  -- Prints: 201 409 422
  print(create.responses["409"].content["application/problem+json"].schema["$ref"])
  -- Prints: #/components/schemas/ProblemDetails

  -- Serve: the development environment answers GET /openapi.json, and the
  -- production environment does not.
  local development = boot("development")
  local served = development:get("/openapi.json")
  print(served.status, served.fields:get("Content-Type"))
  -- Prints: 200	application/json
  local production = boot("production")
  print(production:get("/openapi.json").status)
  -- Prints: 404
end)
