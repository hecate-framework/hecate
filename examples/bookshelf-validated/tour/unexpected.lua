-- A bug in the code: an error that is not a problem. Run it from the project
-- directory: `hecate run tour/unexpected.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A route whose action fails the way a bug or a lost database does. The
-- level 0 leaves out the position of the error in the message.
local flaky = hecate.routes("flaky")
flaky:get("/flaky", {
  name = "flaky.show",
  action = function() error("database connection lost: 10.0.0.5", 0) end,
})

reactor.run(function()
  -- Production: the answer says nothing about the cause.
  local client = test.boot({ routes = { flaky } })
  local failed = client:get("/flaky")
  print(failed.status, pretty(failed:read_json()))
  -- Prints: 500	{
  --   "detail": "The server could not process the request.",
  --   "status": 500,
  --   "title": "Internal Server Error",
  --   "type": "about:blank"
  -- }

  -- Development: `expose_details` adds a `debug` member to the answer.
  local verbose = test.boot({ routes = { flaky }, expose_details = true })
  local debugged = verbose:get("/flaky")
  print(pretty(debugged:read_json().debug))
  -- Prints: {
  --   "error": "string",
  --   "message": "database connection lost: 10.0.0.5"
  -- }
end)
