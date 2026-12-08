-- the module is loaded at the top of the file, before any test runs, as a test file requires the code under test
local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local demo = dofile(here .. "/packages/demo/src/demo.lua")
local test = require("hecate.test")
local T = test.Case("CoversLoad")
function T:test_the_module_answers() self:assert_equal(42, demo.answer()) end
return require("hecate.core").finalise(T)
