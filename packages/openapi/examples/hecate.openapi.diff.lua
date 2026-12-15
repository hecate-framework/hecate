-- Two versions of a contract, as document tables: the second one makes a
-- query parameter required, which a client that does not send it cannot
-- survive. `diff` returns the changes sorted by path; `breaking` tells which
-- ones matter.
local openapi = require("hecate.openapi")

local function contract(required)
  return {
    openapi = openapi.VERSION, info = { title = "Shop", version = "1.0.0" },
    paths = { ["/users"] = { get = { operationId = "listUsers", parameters = {
      { name = "page", ["in"] = "query", required = required, schema = { type = "integer" } } },
      responses = { ["200"] = { description = "OK" } } } } },
  }
end

local changes = openapi.diff(contract(false), contract(true))
for _, change in ipairs(changes) do
  print(("%s breaking=%s"):format(change.kind, change.breaking))
  -- Prints: parameter_required breaking=true
end
