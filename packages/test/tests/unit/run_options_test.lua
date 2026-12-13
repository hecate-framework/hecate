-- The settings of a test run, read from the command line and from the environment: what `hecate test` and
-- `hecate.test.main` give to the one function that runs the tests.
local core = require("hecate.core")
local hecate_test = require("hecate.test")
local settings = require("hecate.test.run_options")
local T = hecate_test.Case("SettingsTest")

local function parse(arguments, environment) return settings.parse(arguments, environment or {}) end

-- the text as a Lua pattern that matches itself (an option name holds `-`, which is a pattern operator)
local function literal(text) return (text:gsub("%p", "%%%0")) end

function T:test_nothing_but_paths_gives_plain_settings()
  local s = parse({ "tests/a_test.lua", "more" })
  self:assert_equal({ "tests/a_test.lua", "more" }, s.paths)
  self:assert_nil(s.jobs)
  self:assert_nil(s.timeout)
  self:assert_nil(s.leaks)
  self:assert_nil(s.coverage)
  self:assert_nil(s.reporters)
end

function T:test_the_selection_flags_are_still_read()
  local s = parse({ "--filter=Health", "--case", "A", "--tag=fast", "--exclude-tag=slow", "x" })
  self:assert_equal("Health", s.filter)
  self:assert_equal({ "A" }, s.cases)
  self:assert_equal({ "fast" }, s.tags)
  self:assert_equal({ "slow" }, s.exclude_tags)
  self:assert_equal({ "x" }, s.paths)
end

function T:test_the_run_flags_are_read()
  local s = parse({ "--jobs=3", "--timeout=2.5", "--leaks", "--announce=test", "--reporter=console", "--reporter", "junit:r.xml" })
  self:assert_equal(3, s.jobs)
  self:assert_equal(2.5, s.timeout)
  self:assert_equal(true, s.leaks)
  self:assert_equal("test", s.announce)
  self:assert_equal({ "console", "junit:r.xml" }, s.reporters)
end

function T:test_the_coverage_flags_are_read()
  local s = parse({ "--coverage=lcov.info", "--coverage-include=/src/", "--coverage-exclude=/gen/", "--coverage-source=src",
    "--coverage-source=lib", "--min-coverage=80", "--min-coverage=packages/core/src/=90" })
  self:assert_equal("lcov.info", s.coverage.lcov)
  self:assert_equal("/src/", s.coverage.include)
  self:assert_equal("/gen/", s.coverage.exclude)
  self:assert_equal({ "src", "lib" }, s.coverage.sources)
  self:assert_equal({ { percent = 80 }, { pattern = "packages/core/src/", percent = 90 } }, s.coverage.minimum)
end

function T:test_a_minimum_alone_turns_coverage_on_without_a_file()
  local s = parse({ "--min-coverage=70" })
  self:assert_not_nil(s.coverage)
  self:assert_nil(s.coverage.lcov)
end

function T:test_the_environment_gives_defaults_that_the_flags_override()
  local environment = { HECATE_TEST_JOBS = "4", HECATE_TEST_TIMEOUT = "30", HECATE_TEST_LEAKS = "1" }
  local s = parse({}, environment)
  self:assert_equal({ 4, 30, true }, { s.jobs, s.timeout, s.leaks })
  local overridden = parse({ "--jobs=2", "--timeout=5" }, environment)
  self:assert_equal({ 2, 5, true }, { overridden.jobs, overridden.timeout, overridden.leaks })
  self:assert_nil(parse({}, { HECATE_TEST_LEAKS = "0" }).leaks)
  self:assert_nil(parse({}, { HECATE_TEST_LEAKS = "" }).leaks)
end

function T:test_a_bad_value_is_refused_and_names_the_option()
  local cases = {
    { { "--jobs=0" }, "--jobs" }, { { "--jobs=1.5" }, "--jobs" }, { { "--jobs=many" }, "--jobs" },
    { { "--timeout=0" }, "--timeout" }, { { "--timeout=soon" }, "--timeout" }, { { "--timeout=-1" }, "--timeout" },
    { { "--announce=all" }, "--announce" }, { { "--min-coverage=101" }, "--min-coverage" },
    { { "--min-coverage=abc" }, "--min-coverage" }, { { "--coverage=" }, "--coverage" },
    { { "--leaks=maybe" }, "--leaks" }, { { "--nope" }, "unknown option" },
  }
  for _, case in ipairs(cases) do
    self:assert_error(function() parse(case[1]) end, { class = core.ArgumentError, pattern = literal(case[2]) })
  end
  self:assert_error(function() parse({}, { HECATE_TEST_JOBS = "x" }) end, { class = core.ArgumentError, pattern = "HECATE_TEST_JOBS" })
  self:assert_error(function() parse({}, { HECATE_TEST_TIMEOUT = "x" }) end, { class = core.ArgumentError, pattern = "HECATE_TEST_TIMEOUT" })
end

function T:test_leaks_can_be_turned_off_by_the_flag()
  self:assert_equal(false, parse({ "--leaks=false" }, { HECATE_TEST_LEAKS = "1" }).leaks)
  self:assert_equal(true, parse({ "--leaks=true" }).leaks)
end

function T:test_validate_checks_settings_that_were_not_read_from_arguments()
  settings.validate({ paths = { "tests" }, jobs = 2, timeout = 5, leaks = true, announce = "suite", reporters = { "tap" },
    coverage = { minimum = { { percent = 90 } } }, stages = { { jobs = 1 } } })
  for _, bad in ipairs({ { jobs = 0 }, { timeout = "x" }, { leaks = "yes" }, { announce = "none?" }, { reporters = "tap" },
      { paths = "tests" }, { stages = "x" }, { coverage = { minimum = { { percent = 200 } } } } }) do
    self:assert_error(function() settings.validate(bad) end, { class = core.ArgumentError })
  end
end

return core.finalise(T)
