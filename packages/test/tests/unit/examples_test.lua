-- The examples included in the website pages are tested files: each one runs without error, and what a line
-- prints is written in a `-- Prints:` block directly under that line (the shared runner
-- `tools/harness/examples.lua`; `docs/architecture/documentation.md`, "Code examples").
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("ExamplesTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"
local NAMES = {
  "hecate.test.Runner", "hecate.test.boot", "hecate.test.check_property", "hecate.test.run_parallel",
  "hecate.test.LineCoverage",
}

function T:test_every_example_runs_and_prints_what_it_says()
  examples.check(self, directory, NAMES)
end

return require("hecate.core").finalise(T)
