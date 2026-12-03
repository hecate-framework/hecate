-- What a log record is: a message, named fields and a context, written as
-- JSON by a sink. Run it from the project directory:
-- `hecate run tour/logging.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")

--- Rewrites a JSON line as indented JSON, members in alphabetical order, so
--- that the output is the same on every run.
local function pretty(line)
  return json.encode(json.decode(line), { pretty = true, canonical = true })
end

-- The lines that the sink writes. A real process writes them to its output.
local lines = {}
local sink = log.JsonLinesSink({
  output = function(line) lines[#lines + 1] = line end,
})
-- A fixed clock keeps the timestamp the same on every run.
local logger = log.Logger({
  name = "bookshelf",
  sinks = { sink },
  clock = function() return 1764633600 end,
})

-- A record is a message and named fields, not a sentence to parse.
logger:warning("slow query", { millis = 120, table = "books" })
print(pretty(lines[1]))
-- Prints: {
--   "code": 4,
--   "fields": {
--     "millis": 120,
--     "table": "books"
--   },
--   "logger": "bookshelf",
--   "message": "slow query",
--   "severity": "warning",
--   "timestamp": "2025-12-02T00:00:00Z"
-- }

-- The severity of the logger is the least urgent one it records.
logger:debug("not recorded")
print(#lines, logger:is_enabled("debug"), logger:is_enabled("warning"))
-- Prints: 1	false	true

-- A child logger adds a context to every record it writes.
local importer = logger:with_context({ job = "import-2026-12" })
importer:informational("started", { rows = 3 })
print(pretty(lines[2]))
-- Prints: {
--   "code": 6,
--   "context": {
--     "job": "import-2026-12"
--   },
--   "fields": {
--     "rows": 3
--   },
--   "logger": "bookshelf",
--   "message": "started",
--   "severity": "informational",
--   "timestamp": "2025-12-02T00:00:00Z"
-- }
