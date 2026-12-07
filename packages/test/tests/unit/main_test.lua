local hecate_test = require("hecate.test")
local main = require("hecate.test.main")
local T = hecate_test.Case("MainTest")
T.synchronous = true -- its tests run a Runner, a reactor or a discovery themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local fixtures = here .. "/../fixtures/parallel"

-- Runs the entry point and returns the exit code, the standard output and the standard error.
local function run(arguments, environment)
  local out, err = {}, {}
  local code = main.run(arguments, {
    environment = environment or {},
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(out), table.concat(err)
end

function T:test_a_passing_file_exits_with_zero_and_prints_tap()
  local code, out = run({ fixtures .. "/a_case.lua" })
  self:assert_equal(0, code)
  self:assert_match("ok 1 %- ParallelA%.test_one", out)
  self:assert_match("ok 2 %- ParallelA%.test_two", out)
end

function T:test_a_failing_test_exits_with_one()
  local code, out = run({ fixtures .. "/b_case.lua" })
  self:assert_equal(1, code)
  self:assert_match("not ok", out)
end

function T:test_a_file_that_does_not_load_exits_with_one_and_names_it()
  local code, _, err = run({ fixtures .. "/c_case.lua" })
  self:assert_equal(1, code)
  self:assert_match("c_case", err)
end

function T:test_selection_options_apply()
  local code, out = run({ "--filter=test_two", fixtures .. "/a_case.lua" })
  self:assert_equal(0, code)
  self:assert_false(out:find("test_one", 1, true) ~= nil)
  self:assert_match("test_two", out)
end

function T:test_an_unknown_option_exits_with_two()
  local code, _, err = run({ "--nope" })
  self:assert_equal(2, code)
  self:assert_match("unknown option", err)
end

function T:test_no_path_exits_with_two()
  local code, _, err = run({})
  self:assert_equal(2, code)
  self:assert_match("no test file or directory", err)
end

function T:test_a_directory_is_discovered()
  local code, out = run({ fixtures .. "/../discovery" })
  self:assert_equal(0, code)
  self:assert_match("FixtureA", out)
end

function T:test_the_timeout_comes_from_the_environment_and_a_bad_value_exits_with_two()
  local code, _, err = run({ fixtures .. "/a_case.lua" }, { HECATE_TEST_TIMEOUT = "soon" })
  self:assert_equal(2, code)
  self:assert_match("HECATE_TEST_TIMEOUT", err)
  self:assert_equal(0, (run({ fixtures .. "/a_case.lua" }, { HECATE_TEST_TIMEOUT = "30" })))
end

function T:test_a_test_over_the_timeout_fails()
  local code, out = run({ fixtures .. "/slow_case.lua" }, { HECATE_TEST_TIMEOUT = "0.05" })
  self:assert_equal(1, code)
  self:assert_match("timeout", out)
end

function T:test_the_leak_check_comes_from_the_environment()
  local code = run({ fixtures .. "/a_case.lua" }, { HECATE_TEST_LEAKS = "1" })
  self:assert_equal(0, code)
  self:assert_equal(0, (run({ fixtures .. "/a_case.lua" }, { HECATE_TEST_LEAKS = "0" })))
end

function T:test_a_file_that_runs_a_reactor_while_it_loads_loads()
  local code, out = run({ here .. "/../fixtures/main/load_runs_reactor_case.lua" })
  self:assert_equal(0, code)
  self:assert_match("LoadRunsReactor%.test_the_value_was_built_at_load", out)
end

function T:test_coverage_counts_the_lines_that_run_while_a_test_file_loads()
  local report = os.tmpname() .. ".lcov"
  local code = run({ here .. "/../fixtures/main/covers_load_case.lua", "--coverage", report, "--coverage-include", "demo%.lua$" })
  self:assert_equal(0, code)
  local file = assert(io.open(report, "rb"))
  local text = file:read("a")
  file:close()
  os.remove(report)
  -- line 1 (`local M = {}`) and line 5 (`M.loaded = true`) run at load, line 3 when the test calls `answer`
  self:assert_match("DA:1,", text)
  self:assert_match("DA:5,", text)
  self:assert_match("DA:3,", text)
end

return require("hecate.core").finalise(T)
