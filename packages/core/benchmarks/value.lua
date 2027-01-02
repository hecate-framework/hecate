-- Micro-benchmark: construction of value objects (shaped like sql.Date and sql.Timestamp), the cost a large result pays
-- for each temporal value.
-- Usage: lua packages/core/benchmarks/value.lua   (from the repository root)
global <const> package, os, print, require, collectgarbage, ipairs
package.path = "packages/core/src/?.lua;packages/core/src/?/init.lua;" .. package.path
local core = require("hecate.core")

local N = 200000

local Date = core.value_class("Date")
function Date:init(year, month, day) self.year, self.month, self.day = year, month, day end
core.finalise(Date)

local Timestamp = core.value_class("Timestamp")
function Timestamp:init(date, hour, minute, second, offset)
  self.date, self.hour, self.minute, self.second, self.offset = date, hour, minute, second, offset
end
core.finalise(Timestamp)

local function run(label, construct)
  collectgarbage()
  local kept = {}
  local start = os.clock()
  for i = 1, N do kept[i] = construct() end
  print(("%s %.0f instances/s"):format(label, N / (os.clock() - start)))
end

for _, case in ipairs({
  { "value date", function() return Date(2024, 2, 29) end },
  { "value timestamp with its date", function() return Timestamp(Date(2024, 2, 29), 13, 14, 15, 0) end },
}) do
  run(case[1], case[2])
end
