-- a test file that runs a reactor while it loads, as a file that builds a fixture at the top does
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local T = test.Case("LoadRunsReactor")
T.synchronous = true
local VALUE = reactor.run(function() return 42 end)
function T:test_the_value_was_built_at_load() self:assert_equal(42, VALUE) end
return require("hecate.core").finalise(T)
