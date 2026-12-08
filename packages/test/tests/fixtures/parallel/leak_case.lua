-- a test that leaves a libuv handle open (a timer that nobody closes)
local test = require("hecate.test")
local T = test.Case("ParallelLeak")
local kept = {}
function T:test_clean() self:assert_true(true) end
function T:test_leaks() kept[#kept + 1] = require("luv").new_timer() end
return require("hecate.core").finalise(T)
