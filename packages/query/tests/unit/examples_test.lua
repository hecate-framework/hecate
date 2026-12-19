-- The examples included in the documentation are tested files (`hecate.test.examples`).
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("QueryExamplesTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"
local NAMES = { "hecate.query.relation", "hecate.query.join" }

function T:test_every_example_runs_and_prints_what_it_says()
  examples.check(self, directory, NAMES)
end

return require("hecate.core").finalise(T)
