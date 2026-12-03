-- A book that is not on the shelf: the action returns a built-in problem.
-- Run it from the project directory: `hecate run tour/not_found.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })

  local missing = client:get("/books/42")
  print(missing.status, missing.fields:get("Content-Type"))
  -- Prints: 404	application/problem+json
  print(json.encode(missing:read_json(), { pretty = true, canonical = true }))
  -- Prints: {
  --   "detail": "No book has this id.",
  --   "id": 42,
  --   "status": 404,
  --   "title": "Not Found",
  --   "type": "about:blank"
  -- }
end)
