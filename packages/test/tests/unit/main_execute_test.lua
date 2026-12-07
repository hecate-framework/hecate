-- `hecate.test.main.execute(settings, io)`: the one function that runs the tests, for `hecate test` and for scripts: in this
-- process or in workers, in stages, with the reporters, the timeout, the leak check and the coverage that the settings ask for.
local hecate_test = require("hecate.test")
local main = require("hecate.test.main")
local T = hecate_test.Case("MainExecuteTest")
T.synchronous = true -- its tests run a Runner, a reactor or a discovery themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local fixtures = here .. "/../fixtures/parallel"
local covered = here .. "/../fixtures/line_coverage"

-- Runs `settings` and returns the exit code, the standard output and the standard error.
local function execute(settings)
  local out, err = {}, {}
  settings.paths = settings.paths or {}
  local code = main.execute(settings, {
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(out), table.concat(err)
end

local function temporary(extension)
  local base = os.tmpname()
  return base .. extension, base
end

-- the text of a file, or an empty text when there is none (an assertion on it then fails with a clear message)
local function read(path)
  local file = io.open(path, "rb")
  if not file then return "" end
  local text = file:read("a")
  file:close()
  return text
end

function T:test_a_passing_file_runs_in_this_process_and_exits_with_zero()
  local code, out = execute({ paths = { fixtures .. "/a_case.lua" } })
  self:assert_equal(0, code)
  self:assert_match("Running 2 test%(s%)", out)
end

function T:test_a_failing_file_exits_with_one_and_a_file_that_does_not_load_is_named()
  self:assert_equal(1, (execute({ paths = { fixtures .. "/b_case.lua" } })))
  local code, _, err = execute({ paths = { fixtures .. "/c_case.lua" } })
  self:assert_equal(1, code)
  self:assert_match("c_case", err)
end

function T:test_a_directory_is_discovered_and_nothing_to_run_is_said()
  local code, out = execute({ paths = { fixtures .. "/../discovery" } })
  self:assert_equal(0, code)
  self:assert_match("Running", out)
  local _, _, err = execute({ paths = { fixtures .. "/a_case.lua" }, filter = "nothing matches this" })
  self:assert_match("no test matches the selection", err)
end

function T:test_the_selection_applies()
  local _, out = execute({ paths = { fixtures .. "/a_case.lua" }, filter = "test_two", reporters = { "tap" } })
  self:assert_match("test_two", out)
  self:assert_nil(out:find("test_one", 1, true))
end

function T:test_bad_settings_exit_with_two_and_say_why()
  local code, _, err = execute({ paths = { fixtures .. "/a_case.lua" }, jobs = 0 })
  self:assert_equal(2, code)
  self:assert_match("jobs", err)
  local none, _, none_err = execute({ paths = {} })
  self:assert_equal(2, none)
  self:assert_match("no test file or directory", none_err)
  local unknown, _, unknown_err = execute({ paths = { fixtures .. "/a_case.lua" }, reporters = { "xunit" } })
  self:assert_equal(2, unknown)
  self:assert_match("unknown reporter", unknown_err)
end

function T:test_the_timeout_and_the_leak_check_apply_in_this_process()
  local code, out = execute({ paths = { fixtures .. "/slow_case.lua" }, timeout = 0.2, reporters = { "tap" } })
  self:assert_equal(1, code)
  self:assert_match("timeout of 0.2 s", out)
  local leaking = execute({ paths = { fixtures .. "/leak_case.lua" } })
  self:assert_equal(0, leaking, "a leak goes unseen unless the check is asked for")
  self:assert_equal(1, (execute({ paths = { fixtures .. "/leak_case.lua" }, leaks = true })))
end

function T:test_jobs_runs_the_files_in_workers_with_the_same_settings()
  local code, out = execute({ paths = { fixtures .. "/a_case.lua", fixtures .. "/b_case.lua" }, jobs = 2, reporters = { "tap" } })
  self:assert_equal(1, code)
  self:assert_match("ParallelA%.test_one", out)
  self:assert_match("ParallelB%.test_fails", out)
  local slow = execute({ paths = { fixtures .. "/slow_case.lua" }, jobs = 1, timeout = 0.2 })
  self:assert_equal(1, slow, "the timeout reaches the workers")
end

function T:test_stages_run_the_files_in_the_order_the_stages_give()
  local code, out = execute({
    paths = { fixtures .. "/a_case.lua", fixtures .. "/b_case.lua", fixtures .. "/g_case.lua" },
    stages = { { match = "g_case", jobs = 1 }, { jobs = 2 } }, reporters = { "tap" },
  })
  self:assert_equal(1, code)
  local noise = out:find("ParallelG%.test_noise_is_ignored")
  local first = out:find("ParallelA%.test_one")
  self:assert_true(noise ~= nil and first ~= nil and noise < first, "the stage of g_case comes first: " .. out)
end

function T:test_reporters_can_write_to_files_and_to_the_output_together()
  local path, base = temporary(".xml")
  local code, out = execute({ paths = { fixtures .. "/a_case.lua" }, reporters = { "console", "junit:" .. path } })
  local xml = read(path)
  os.remove(path)
  os.remove(base)
  self:assert_equal(0, code)
  self:assert_match("Running 2 test%(s%)", out)
  self:assert_match("<testsuites", xml)
end

function T:test_the_announcement_names_the_file_when_it_starts()
  local _, out = execute({ paths = { fixtures .. "/a_case.lua" }, announce = "suite" })
  self:assert_match("RUN\t[^\n]*a_case%.lua\n", out)
end

function T:test_coverage_writes_the_lcov_file_and_counts_sources_that_no_test_loaded()
  local path, base = temporary(".info")
  local code, _, err = execute({
    paths = { fixtures .. "/d_case.lua" },
    coverage = { lcov = path, include = "fixtures/line_coverage/", sources = { covered } },
  })
  local lcov = read(path)
  os.remove(path)
  os.remove(base)
  self:assert_equal(0, code)
  self:assert_match("SF:[^\n]*sample%.lua\n", lcov)
  self:assert_match("SF:[^\n]*unloaded%.lua\n", lcov, "a source that no test loaded is in the report")
  self:assert_match("DA:3,0\n", lcov)
  self:assert_match("coverage: %d+%.%d%%", err)
end

function T:test_a_minimum_that_is_missed_fails_the_run_and_one_that_is_met_does_not()
  local settings = function(minimum)
    return { paths = { fixtures .. "/d_case.lua" },
      coverage = { include = "fixtures/line_coverage/", sources = { covered }, minimum = minimum } }
  end
  local met = execute(settings({ { percent = 1 } }))
  self:assert_equal(0, met)
  local code, _, err = execute(settings({ { percent = 100 } }))
  self:assert_equal(1, code)
  self:assert_match("under the minimum of 100%%", err)
  local bad = execute(settings({ { pattern = "nothing/like/this", percent = 10 } }))
  self:assert_equal(1, bad, "a pattern that matches no source is a problem")
end

function T:test_coverage_in_workers_is_merged()
  local path, base = temporary(".info")
  local code = execute({
    paths = { fixtures .. "/d_case.lua" }, jobs = 1,
    coverage = { lcov = path, include = "fixtures/line_coverage/" },
  })
  local lcov = read(path)
  os.remove(path)
  os.remove(base)
  self:assert_equal(0, code)
  self:assert_match("SF:[^\n]*sample%.lua\n", lcov)
  self:assert_match("DA:4,[1-9]", lcov)
end

return require("hecate.core").finalise(T)
