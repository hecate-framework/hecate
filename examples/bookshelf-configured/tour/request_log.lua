-- The records of a request: the same id on all of them. Run it from the
-- project directory: `hecate run tour/request_log.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Rewrites a JSON line as indented JSON, members in alphabetical order, so
--- that the output is the same on every run.
local function pretty(line)
  return json.encode(json.decode(line), { pretty = true, canonical = true })
end

-- The records of the application, as lines of JSON. A fixed clock keeps the
-- timestamp the same on every run.
local records = {}
local logger = log.Logger({
  name = "bookshelf",
  clock = function() return 1764633600 end,
  sinks = { log.JsonLinesSink({ output = function(line) records[#records + 1] = line end }) },
})
-- The domain asks `log.default()`. A real application has the logger that
-- the kernel builds from the `logging.*` keys installed at boot.
log.set_default(logger)

reactor.run(function()
  local client = test.boot(bookshelf.options({ logger = logger }))
  client:post("/authors", { json = { name = "Frank Herbert" } })

  -- The filter of the bookshelf tags every record of a request with its id.
  -- The domain logs a book added; the id is the one the client sent.
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    fields = { ["X-Request-Id"] = "req-42" },
  })
  print(pretty(records[1]))
  -- Prints: {
  --   "code": 6,
  --   "context": {
  --     "request_id": "req-42"
  --   },
  --   "fields": {
  --     "book_id": 1,
  --     "isbn": "9780441172719"
  --   },
  --   "logger": "bookshelf",
  --   "message": "book added",
  --   "severity": "informational",
  --   "timestamp": "2025-12-02T00:00:00Z"
  -- }

  -- A request that breaks the contract is refused before the action runs:
  -- the kernel records it, with the same kind of context.
  client:post("/books", {
    json = { title = "" },
    fields = { ["X-Request-Id"] = "req-43" },
  })
  print(pretty(records[2]))
  -- Prints: {
  --   "code": 4,
  --   "context": {
  --     "request_id": "req-43"
  --   },
  --   "fields": {
  --     "codes": [
  --       "required",
  --       "required",
  --       "min_length"
  --     ],
  --     "method": "POST",
  --     "path": "/books",
  --     "reason": "invalid_input",
  --     "status": 422
  --   },
  --   "logger": "bookshelf",
  --   "message": "request refused",
  --   "severity": "warning",
  --   "timestamp": "2025-12-02T00:00:00Z"
  -- }

  -- A book refused by the domain (a duplicate ISBN) is a problem below 500:
  -- a normal answer, so it logs nothing.
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(#records)
  -- Prints: 2
end)
