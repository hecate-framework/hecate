global <const> require, ipairs, debug, pairs, io, os, math, tonumber, assert, select
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local hecate_test = require("hecate.test")
local T = hecate_test.Case("ParallelTest")
T.synchronous = true -- its tests run a Runner, a reactor or a discovery themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local fixtures = here .. "/../fixtures/parallel"

local function run(paths, options)
  local events = {}
  options = options or {}
  options.reporter = { handle = function(_, event) events[#events + 1] = event end }
  local summary = reactor.run(hecate_test.run_parallel, paths, options)
  return summary, events
end

function T:test_files_run_in_workers_and_replay_in_path_order()
  local summary, events = run({ fixtures .. "/b_case.lua", fixtures .. "/a_case.lua" }, { jobs = 2 })
  self:assert_equal(3, summary.total)
  self:assert_equal(2, summary.passed)
  self:assert_equal(1, summary.failed)
  self:assert_false(summary.ok)
  self:assert_equal(1, summary.exit_code)
  self:assert_equal("run_started", events[1].type)
  self:assert_equal(3, events[1].total)
  self:assert_equal(2, events[1].suites)
  self:assert_equal("run_finished", events[#events].type)
  self:assert_equal({ "ParallelB.test_fails", "ParallelA.test_one", "ParallelA.test_two" },
    { summary.results[1].name, summary.results[2].name, summary.results[3].name })
end

function T:test_runner_options_reach_the_workers()
  local summary = run({ fixtures .. "/a_case.lua" }, { filter = "test_two" })
  self:assert_equal(1, summary.total)
  self:assert_true(summary.ok)
end

function T:test_a_file_that_does_not_load_is_an_errored_suite()
  local summary = run({ fixtures .. "/c_case.lua" })
  self:assert_equal(1, summary.errored)
  self:assert_true(summary.results[1].message:find("does not load", 1, true) ~= nil)
end

function T:test_one_job_gives_the_same_result()
  local summary = run({ fixtures .. "/a_case.lua", fixtures .. "/b_case.lua" }, { jobs = 1 })
  self:assert_equal(3, summary.total)
end

function T:test_jobs_must_be_a_positive_integer()
  self:assert_error(function() run({}, { jobs = 0 }) end, { class = core.ArgumentError })
end

function T:test_a_corrupt_result_is_an_errored_suite_and_the_run_goes_on()
  local summary = run({ fixtures .. "/e_case.lua", fixtures .. "/a_case.lua" }, { jobs = 1 })
  self:assert_equal(1, summary.errored)
  self:assert_equal(2, summary.passed)
  self:assert_match("unreadable", summary.results[1].message)
end

function T:test_a_worker_that_exits_without_a_result_is_an_errored_suite()
  local summary = run({ fixtures .. "/f_case.lua" })
  self:assert_equal(1, summary.errored)
  self:assert_match("code 3", summary.results[1].message)
end

function T:test_what_a_test_prints_to_standard_output_is_dropped()
  local summary = run({ fixtures .. "/g_case.lua" })
  self:assert_true(summary.ok)
  self:assert_equal(1, summary.passed)
end

function T:test_failing_workers_never_hold_the_other_files_back()
  local paths = {}
  for _, name in ipairs({ "a_case", "e_case", "f_case", "b_case", "e_case", "g_case" }) do
    paths[#paths + 1] = fixtures .. "/" .. name .. ".lua"
  end
  local summary = run(paths, { jobs = 2 })
  -- a_case (2 tests) and b_case (1 failing) and g_case (1) run; e_case (twice) and f_case are errored suites
  self:assert_equal(3, summary.errored)
  self:assert_equal(3, summary.passed)
  self:assert_equal(1, summary.failed)
end

function T:test_events_reach_the_reporter_while_the_files_still_run()
  local times = {}
  local reporter = { handle = function(_, event)
    times[#times + 1] = { type = event.type, name = event.test, at = reactor.now() }
  end }
  local summary = reactor.run(hecate_test.run_parallel, { fixtures .. "/slow_case.lua" }, { reporter = reporter })
  self:assert_true(summary.ok)
  local fast, finished
  for _, entry in ipairs(times) do
    if entry.type == "test_finished" and entry.name == "ParallelSlow.test_a_fast" then fast = entry.at end
    if entry.type == "run_finished" then finished = entry.at end
  end
  self:assert_true(fast ~= nil and finished ~= nil)
  self:assert_true(finished - fast >= 0.3, ("the first result came %.2f s before the end"):format(finished - fast))
end

function T:test_the_plan_is_known_before_the_first_event()
  local _, events = run({ fixtures .. "/a_case.lua", fixtures .. "/b_case.lua" })
  self:assert_equal("run_started", events[1].type)
  self:assert_equal(3, events[1].total)
  self:assert_equal(2, events[1].suites)
  self:assert_equal("suite_started", events[2].type)
end

function T:test_an_empty_list_is_an_empty_successful_run()
  local summary = run({})
  self:assert_equal(0, summary.total)
  self:assert_true(summary.ok)
  self:assert_true(summary.empty)
end

function T:test_a_missing_interpreter_is_an_errored_suite_not_an_error()
  local summary = run({ fixtures .. "/a_case.lua" }, { lua = fixtures .. "/no-such-interpreter" })
  self:assert_equal(1, summary.errored)
  self:assert_match("cannot start a worker", summary.results[1].message)
end

function T:test_the_interpreter_is_the_smallest_index_of_arg()
  local parallel = require("hecate.test.parallel")
  self:assert_equal("lua55", parallel.interpreter({ [0] = "s.lua", [-1] = "-W", [-2] = "lua55" }))
  self:assert_equal("lua", parallel.interpreter({ [0] = "s.lua", [-1] = "lua" }))
  self:assert_equal("lua", parallel.interpreter({ [0] = "s.lua", [-1] = "-e", [-2] = "x=1", [-3] = "lua" }))
  self:assert_nil(parallel.interpreter(nil))
  self:assert_nil(parallel.interpreter({ [0] = "s.lua" }))
end

function T:test_a_recorder_with_a_predicate_cannot_be_used_by_workers()
  local coverage = hecate_test.LineCoverage({ include = function() return true end })
  self:assert_error(function() run({ fixtures .. "/a_case.lua" }, { coverage = coverage }) end,
    { class = core.ArgumentError })
end

function T:test_options_are_flat_and_unknown_ones_are_refused()
  local summary = run({ fixtures .. "/a_case.lua" }, { cases = { "ParallelA" }, tags = nil, exclude_tags = { "none" } })
  self:assert_equal(2, summary.total)
  ---@type any
  local nested, typo = { runner = { filter = "x" } }, { job = 2 }
  self:assert_error(function() run({}, nested) end, { class = core.ArgumentError })
  self:assert_error(function() run({}, typo) end, { class = core.ArgumentError })
end

function T:test_events_replay_in_the_order_of_the_paths_not_of_completion()
  local summary = run({ fixtures .. "/slow_case.lua", fixtures .. "/a_case.lua" }, { jobs = 2 })
  self:assert_match("^ParallelSlow", summary.results[1].name)
  self:assert_match("^ParallelSlow", summary.results[2].name)
  self:assert_match("^ParallelA", summary.results[3].name)
end

function T:test_workers_report_coverage_with_several_jobs()
  local coverage = hecate_test.LineCoverage({ include = "fixtures/line_coverage/" })
  local d = fixtures .. "/d_case.lua"
  local summary = reactor.run(hecate_test.run_parallel, { d, d }, { jobs = 2, coverage = coverage })
  self:assert_true(summary.ok)
  for path, lines in pairs(coverage:hits()) do
    if path:find("sample.lua", 1, true) then self:assert_true(lines[4] >= 2, "both workers must have counted") end
  end
end

function T:test_a_timeout_reaches_the_workers_and_fails_only_the_slow_test()
  local summary = run({ fixtures .. "/slow_case.lua" }, { jobs = 1, timeout = 0.2 })
  self:assert_equal(2, summary.total)
  self:assert_equal(1, summary.passed)
  self:assert_equal(1, summary.failed)
  local slow
  for _, result in ipairs(summary.results) do if result.name == "ParallelSlow.test_b_slow" then slow = result end end
  self:assert_equal("failed", slow.status)
  self:assert_match("timeout of 0.2 s", slow.message)
end

function T:test_the_leak_check_reaches_the_workers()
  local without = run({ fixtures .. "/leak_case.lua" }, { jobs = 1 })
  self:assert_true(without.ok, "a leak goes unseen unless the check is asked for")
  local with = run({ fixtures .. "/leak_case.lua" }, { jobs = 1, leaks = true })
  self:assert_equal(1, with.failed)
  local leaked
  for _, result in ipairs(with.results) do if result.status == "failed" then leaked = result end end
  self:assert_match("leaked 1 libuv handle", leaked.message)
end

function T:test_a_bad_timeout_or_leaks_is_refused_before_any_worker_starts()
  ---@type any
  local bad = "soon"
  self:assert_error(function() reactor.run(hecate_test.run_parallel, { fixtures .. "/a_case.lua" }, { timeout = bad }) end,
    { class = core.ArgumentError })
  self:assert_error(function() reactor.run(hecate_test.run_parallel, { fixtures .. "/a_case.lua" }, { leaks = bad }) end,
    { class = core.ArgumentError })
end

-- Stages: the files of a stage run together (up to its jobs), and a stage ends before the next one starts.
local stage_fixtures = here .. "/../fixtures/stages"

local STAGE_NAMES = { "a", "b", "c", "d", "ca", "cb", "cc" }

local function read_log()
  local times = {}
  for _, name in ipairs(STAGE_NAMES) do
    local file = io.open(stage_fixtures .. "/out/" .. name .. ".txt", "rb")
    if file then
      for line in file:lines() do
        local what, at = line:match("^%w+ (%w+) ([%d%.]+)%s*$")
        if what then times[name .. "_" .. what] = tonumber(at) end
      end
      file:close()
    end
  end
  return times
end

local function clear_log()
  for _, name in ipairs(STAGE_NAMES) do os.remove(stage_fixtures .. "/out/" .. name .. ".txt") end
end

function T:test_stages_overlap_inside_a_stage_and_never_across_stages()
  clear_log()
  local paths = {}
  for index, name in ipairs({ "a", "b", "c", "d" }) do paths[index] = stage_fixtures .. "/" .. name .. "_case.lua" end
  local summary, events = run(paths, { jobs = 4, stages = { { size = 2, jobs = 2 }, { size = 2, jobs = 1 } } })
  local at = read_log()
  clear_log()
  self:assert_true(summary.ok)
  self:assert_equal(4, summary.passed)
  -- a and b run together: each starts before the other ends
  self:assert_true(at.a_start < at.b_end and at.b_start < at.a_end, "the first stage runs two files at once")
  -- c waits for the whole first stage, d for c
  self:assert_true(at.c_start >= math.max(at.a_end, at.b_end), "the second stage starts after the first one ended")
  self:assert_true(at.d_start >= at.c_end, "a stage of one job runs its files one at a time")
  -- the events are those of the files in path order, as without stages
  local suites = {}
  for _, event in ipairs(events) do if event.type == "suite_started" then suites[#suites + 1] = event.suite end end
  self:assert_equal(paths, suites) -- a suite is named after its file
end

-- The collection of a case: its files never run at the same time as one another, whatever the jobs; another collection, or none, may.
function T:test_files_of_a_collection_never_overlap_and_other_files_may()
  clear_log()
  local paths = {}
  for index, name in ipairs({ "ca", "cb", "cc" }) do paths[index] = stage_fixtures .. "/" .. name .. "_case.lua" end
  local summary = run(paths, { jobs = 3 })
  local at = read_log()
  clear_log()
  self:assert_true(summary.ok)
  self:assert_equal(3, summary.passed)
  -- ca and cb share the collection x: one ends before the other starts
  self:assert_true(at.ca_end <= at.cb_start or at.cb_end <= at.ca_start, "the files of one collection ran at the same time")
  -- cc is in another collection: it runs while the first of x runs
  self:assert_true(at.cc_start < at.ca_end and at.cc_start < at.cb_end, "a file of another collection waited for the first one")
end

function T:test_a_collection_that_is_not_a_text_is_an_errored_file()
  local path = os.tmpname() .. ".lua"
  local file = assert(io.open(path, "w"))
  file:write('local T = require("hecate.test").Case("BadCollection")\nT.collection = 42\nfunction T:test_x() end\nreturn require("hecate.core").finalise(T)\n')
  file:close()
  local summary = run({ path }, { jobs = 1 })
  os.remove(path)
  self:assert_false(summary.ok)
  self:assert_equal(1, summary.errored)
end

function T:test_stages_that_do_not_add_up_to_the_files_are_refused()
  local paths = { fixtures .. "/a_case.lua", fixtures .. "/b_case.lua" }
  for _, stages in ipairs({ { { size = 1, jobs = 1 } }, { { size = 3, jobs = 1 } }, {} }) do
    self:assert_error(function() reactor.run(hecate_test.run_parallel, paths, { stages = stages }) end,
      { class = core.ArgumentError, pattern = "stages" })
  end
  self:assert_error(function() reactor.run(hecate_test.run_parallel, paths, { stages = { { size = 2, jobs = 0 } } }) end,
    { class = core.ArgumentError, pattern = "stages" })
end

-- A worker records from the moment it starts: the top-level code of the modules it loads before the test file counts.
function T:test_a_worker_records_the_code_it_runs_while_it_loads_the_framework()
  local source = assert(io.open("packages/test/src/hecate/test/parallel.lua", "rb"))
  local text = source:read("a")
  source:close()
  local line = 0
  for number, content in (text .. "\n"):gmatch("()([^\n]*)\n") do
    if content == "local M = {}" then line = select(2, text:sub(1, number):gsub("\n", "")) + 1 break end
  end
  self:assert_true(line > 0, "the fixture line is in the file")
  local coverage = hecate_test.LineCoverage({ include = "hecate/test/parallel%.lua$" })
  run({ fixtures .. "/a_case.lua" }, { jobs = 1, coverage = coverage })
  local hits
  for path, lines in pairs(coverage:hits()) do if path:find("hecate/test/parallel.lua", 1, true) then hits = lines end end
  self:assert_not_nil(hits, "the file is in the hits")
  self:assert_true(hits[line] ~= nil, "the line `local M = {}`, run when the worker loaded the module, is recorded")
end

return core.finalise(T)
