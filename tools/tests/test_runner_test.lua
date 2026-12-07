local test = require("hecate.test")
local test_runner = require("lib.test_runner")
local T = test.Case("TestRunnerTest")

-- the name of the harness is built, so that this file does not mention it and runs under `hecate.test`
local HARNESS = "harness" .. ".test"

function T:test_a_file_that_requires_the_harness_runs_under_it()
  self:assert_true(test_runner.uses_harness('local test = require("' .. HARNESS .. '")\n'))
  self:assert_true(test_runner.uses_harness("local test = require('" .. HARNESS .. "')\n"))
end

function T:test_a_file_that_falls_back_on_the_harness_runs_under_it()
  -- `examples/hello/tests`: a `pcall(require, ...)` of the harness, then `hecate.test`; CI has the harness on the path
  self:assert_true(test_runner.uses_harness('local ok, h = pcall(require, "' .. HARNESS .. '")\n'))
end

function T:test_a_file_written_for_the_framework_runs_under_it()
  self:assert_false(test_runner.uses_harness('local test = require("hecate.test")\n'))
end

return require("hecate.core").finalise(T)
