-- What never reaches the log: secrets, by name and by wrapper. Run it from
-- the project directory: `hecate run tour/redaction.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")

local lines = {}
local sink = log.JsonLinesSink({
  output = function(line) lines[#lines + 1] = line end,
})
-- The names of `log.DEFAULT_REDACT` are protected: this is what the logger of
-- the application is built with.
local logger = log.Logger({ sinks = { sink }, redact = log.DEFAULT_REDACT })

--- The `fields` of the last record, as indented JSON.
local function last_fields()
  local record = json.decode(lines[#lines])
  return json.encode(record.fields, { pretty = true, canonical = true })
end

-- By name, at any depth, whatever the case of the name.
logger:error("login failed", {
  user = "ada",
  password = "hunter2",
  headers = { Authorization = "Bearer abc.def" },
})
print(last_fields())
-- Prints: {
--   "headers": {
--     "Authorization": "[redacted]"
--   },
--   "password": "[redacted]",
--   "user": "ada"
-- }

-- By wrapper: a `Secret` is hidden under any name.
logger:error("payment refused", { card = log.Secret("4111 1111 1111 1111") })
print(last_fields())
-- Prints: {
--   "card": "[redacted]"
-- }

-- Your own names: copy the list, add to the copy, give it to the logger.
local names = table.move(log.DEFAULT_REDACT, 1, #log.DEFAULT_REDACT, 1, {})
names[#names + 1] = "email"
local own = log.Logger({ sinks = { sink }, redact = names })
own:informational("signed up", { email = "ada@example.org", plan = "free" })
print(last_fields())
-- Prints: {
--   "email": "[redacted]",
--   "plan": "free"
-- }

-- Redaction looks at field names, never at the text of a message.
logger:error("login failed for hunter2")
print(json.decode(lines[#lines]).message)
-- Prints: login failed for hunter2
