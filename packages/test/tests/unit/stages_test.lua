-- Stages: which test files may run at the same time and which must run one at a time (OQ-165, option A). A stage is
-- `{ match = <Lua pattern or list of them>, jobs = <workers> }`; a file belongs to the first stage whose pattern matches it;
-- a stage without `match` takes what is left. A file that no stage takes runs in a stage of its own, one at a time.
local core = require("hecate.core")
local hecate_test = require("hecate.test")
local stages = require("hecate.test.stages")
local T = hecate_test.Case("StagesTest")

local FILES = {
  "pkg/tests/unit/a_test.lua",
  "pkg/tests/integration/b_test.lua",
  "pkg/tests/unit/c_test.lua",
  "pkg/tests/conformance/d_test.lua",
  "other/e_test.lua",
}

function T:test_files_are_arranged_stage_by_stage_in_their_own_order()
  local spec = { { match = { "/tests/unit/", "/tests/conformance/" }, jobs = 4 }, { jobs = 1 } }
  local ordered, plan = stages.arrange(FILES, spec)
  self:assert_equal({
    "pkg/tests/unit/a_test.lua", "pkg/tests/unit/c_test.lua", "pkg/tests/conformance/d_test.lua",
    "pkg/tests/integration/b_test.lua", "other/e_test.lua",
  }, ordered)
  self:assert_equal({ { size = 3, jobs = 4 }, { size = 2, jobs = 1 } }, plan)
end

function T:test_the_first_matching_stage_takes_a_file()
  local ordered, plan = stages.arrange(FILES, { { match = "/unit/", jobs = 2 }, { match = "_test%.lua$", jobs = 3 } })
  self:assert_equal({ 2, 3 }, { plan[1].jobs, plan[2].jobs })
  self:assert_equal({ 2, 3 }, { plan[1].size, plan[2].size })
  self:assert_equal("pkg/tests/unit/a_test.lua", ordered[1])
end

function T:test_files_that_no_stage_takes_run_one_at_a_time_after_the_others()
  local ordered, plan = stages.arrange(FILES, { { match = "/unit/", jobs = 4 } })
  self:assert_equal({ { size = 2, jobs = 4 }, { size = 3, jobs = 1 } }, plan)
  self:assert_equal("pkg/tests/integration/b_test.lua", ordered[3])
end

function T:test_a_stage_that_takes_no_file_is_dropped()
  local _, plan = stages.arrange(FILES, { { match = "/nothing/", jobs = 8 }, { match = "/unit/", jobs = 2 }, { jobs = 1 } })
  self:assert_equal({ { size = 2, jobs = 2 }, { size = 3, jobs = 1 } }, plan)
end

function T:test_the_jobs_option_changes_the_stages_that_allow_concurrency_and_not_the_serial_ones()
  local spec = { { match = "/unit/", jobs = 2 }, { match = "/conformance/" }, { jobs = 1 } }
  local _, plan = stages.arrange(FILES, spec, { jobs = 8 })
  -- a stage with jobs above one takes the option; a stage with no jobs takes it too; jobs = 1 stays serial
  self:assert_equal({ { size = 2, jobs = 8 }, { size = 1, jobs = 8 }, { size = 2, jobs = 1 } }, plan)
  local _, without = stages.arrange(FILES, spec)
  self:assert_equal({ { size = 2, jobs = 2 }, { size = 1, jobs = 1 }, { size = 2, jobs = 1 } }, without)
end

function T:test_no_stage_at_all_is_one_serial_stage()
  local ordered, plan = stages.arrange(FILES, nil)
  self:assert_equal(FILES, ordered)
  self:assert_equal({ { size = 5, jobs = 1 } }, plan)
  local _, parallel = stages.arrange(FILES, {}, { jobs = 4 })
  self:assert_equal({ { size = 5, jobs = 4 } }, parallel)
end

function T:test_no_file_is_no_stage()
  local ordered, plan = stages.arrange({}, { { jobs = 2 } })
  self:assert_equal({}, ordered)
  self:assert_equal({}, plan)
end

function T:test_a_bad_stage_is_refused_with_the_reason()
  local function refused(spec, pattern)
    self:assert_error(function() stages.arrange(FILES, spec) end, { class = core.ArgumentError, pattern = pattern })
  end
  refused("unit", "list of stages")
  refused({ "unit" }, "must be a table")
  refused({ { jobs = 0 } }, "jobs")
  refused({ { jobs = 1.5 } }, "jobs")
  refused({ { jobs = "all" } }, "jobs")
  refused({ { match = 5 } }, "match")
  refused({ { match = { "ok", 5 } } }, "match")
  refused({ { match = "[" } }, "not a valid Lua pattern")
  refused({ { jobs = 1 }, { match = "/unit/" } }, "last")
  refused({ { jobs = 1 }, { jobs = 2 } }, "only one stage")
  refused({ { macth = "/unit/" } }, "unknown key")
end

function T:test_a_bad_jobs_option_is_refused()
  self:assert_error(function() stages.arrange(FILES, {}, { jobs = 0 }) end, { class = core.ArgumentError, pattern = "jobs" })
end

return core.finalise(T)
