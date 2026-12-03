-- Check the contract of the bookshelf: lint it and compare two versions. Run
-- it from the project directory: `hecate run tour/contract_check.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local openapi = require("hecate.openapi")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")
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
  local _, app = boot("development")
  local contract = json.decode(app:contract())

  -- Lint: the contract of the bookshelf has no error. The warnings say that
  -- no response carries an example.
  local errors, warnings = 0, 0
  for _, finding in ipairs(openapi.lint(contract)) do
    if finding.severity == "error" then errors = errors + 1 else warnings = warnings + 1 end
  end
  print(errors, warnings)
  -- Prints: 0	9

  -- A route that declares no response is an error of the contract.
  local draft = hecate.routes("draft")
  draft:get("/draft", { name = "draft.show", action = function() return {} end })
  local unfinished = hecate.Application({
    routes = { draft },
    openapi = { info = { title = "draft", version = "0" } },
  })
  unfinished:boot()
  for _, finding in ipairs(openapi.lint(json.decode(unfinished:contract()))) do
    print(finding.severity, finding.rule, finding.path)
    -- Prints: warning	description-missing	GET /draft
    -- error	response-undocumented	GET /draft
  end

  -- Diff: make `year` required in a copy of the contract. An existing client
  -- that does not send it would now be refused: the change is breaking.
  local later = json.decode(app:contract())
  local later_body = later.paths["/books"].post.requestBody.content["application/json"].schema
  later_body.required[#later_body.required + 1] = "year"
  for _, change in ipairs(openapi.diff(contract, later)) do
    print(change.breaking, change.kind, change.path)
    -- Prints: true	required_added	POST /books requestBody/application/json
  end
end)
