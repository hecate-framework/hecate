-- The examples included in the documentation are tested files: each one runs without error, and what a line
-- prints is written in a `-- Prints:` block directly under that line (the shared runner
-- `tools/harness/examples.lua` checks both; `docs/architecture/documentation.md`, "Code examples").
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("HecateExamplesTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"
local NAMES = { "hecate.problem", "hecate.Application.filters", "hecate.Application.feature_modules", "hecate.filter.authentication_and_cors",
  "hecate.declare_a_route" }

function T:test_every_example_runs_and_prints_what_it_says()
  examples.check(self, directory, NAMES)
end

return require("hecate.core").finalise(T)
