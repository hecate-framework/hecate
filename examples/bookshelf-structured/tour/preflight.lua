-- The checks of "Before going to production", as a script that you can run
-- in CI against the production configuration. Run it from the project
-- directory: `hecate run tour/preflight.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the script runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- The environment of the deployment, as the platform sets it: the password
-- comes from outside the repository.
local variables = { HECATE_ENV = "production", HECATE_DATABASE__PASSWORD = "s3cr3t" }
local configuration = settings.load({
  directory = root .. "/config",
  getenv = function(name) return variables[name] end,
})

--- One line of the report: ok or FAIL, then what was checked.
---@param passed boolean
---@param what string
---@return string
local function report(passed, what)
  return (passed and "ok    " or "FAIL  ") .. what
end

print(report(configuration:environment() == "production", "the environment is production"))
-- Prints: ok    the environment is production
print(report(configuration:get("errors.expose_details") == false, "error details are off"))
-- Prints: ok    error details are off
print(report(configuration:get("requests.inputs") == "strict", "undeclared parameters are refused"))
-- Prints: ok    undeclared parameters are refused
print(report(configuration:get("logging.severity") ~= "debug", "the severity is not debug"))
-- Prints: ok    the severity is not debug
local sinks = configuration:get("logging.sinks")
print(report(sinks[1] == "json_lines", "the log is written as JSON lines"))
-- Prints: ok    the log is written as JSON lines
print(report(tostring(configuration:get("database.password")) == "[redacted]", "the password is wrapped"))
-- Prints: ok    the password is wrapped
print(report(not configuration:describe():find("s3cr3t", 1, true), "describe() hides the password"))
-- Prints: ok    describe() hides the password

-- The contract is not served by default in production.
reactor.run(function()
  local quiet = log.Logger({ sinks = { log.MemorySink() } })
  log.set_default(quiet)
  local client = test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
  print(report(client:get("/openapi.json").status == 404, "the contract is not served"))
  -- Prints: ok    the contract is not served
end)
