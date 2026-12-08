-- A reporter that gives every event to several reporters, in the order they were given: the console on the terminal
-- and JUnit XML in a file, for example.
global <const> require, ipairs

local core = require("hecate.core")

--- Sends each event to every reporter of a list.
---@class hecate.test.MultiReporter : hecate.test.Reporter
---@overload fun(reporters: hecate.test.Reporter[]): hecate.test.MultiReporter
local MultiReporter = core.class("MultiReporter")

--- Creates a reporter that gives its events to `reporters`.
---@param reporters hecate.test.Reporter[]
function MultiReporter:init(reporters)
  self._reporters = reporters
end

--- Handles one event of the run.
---@param event hecate.test.Event
function MultiReporter:handle(event)
  for _, reporter in ipairs(self._reporters) do reporter:handle(event) end
end

return core.finalise(MultiReporter)
