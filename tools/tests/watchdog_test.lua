local test = require("hecate.test")
local util = require("lib.util")
local T = test.Case("WatchdogTest")

local is_windows = package.config:sub(1, 1) == "\\"
local root = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):match("^(.*)/tests/[^/]*$") or "."

--- Runs `tools/test_file.lua` on a test file written for the occasion, with a one-second timeout, and returns its output
--- and whether it succeeded.
local function run_file(text)
  local base = os.tmpname()
  local path = base .. ".lua" -- the entry point takes a name ending in `.lua` for a file, anything else is a directory
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
  local command = { util.quote(util.interpreter()), util.quote(root .. "/test_file.lua"), util.quote(path), util.quote(root) }
  for _, name in ipairs(util.list_dir(root .. "/../packages")) do
    command[#command + 1] = util.quote(root .. "/../packages/" .. name .. "/src")
  end
  local env = is_windows and "set HECATE_TEST_TIMEOUT=1&& " or "HECATE_TEST_TIMEOUT=1 "
  local out, ok = util.capture(env .. table.concat(command, " ") .. " 2>&1")
  os.remove(path)
  os.remove(base)
  return out, ok
end

function T:test_a_test_that_never_suspends_is_killed_and_the_file_fails()
  local out, ok = run_file([[
local test = require("hecate.test")
local C = test.Case("Hang")
function C:test_quick() end
function C:test_spins() while true do end end
return require("hecate.core").finalise(C)
]])
  self:assert_false(ok, out)
  self:assert_match("timed out", out)
  self:assert_match("HECATE_TEST_TIMEOUT", out)
  -- the result of the test that finished is reported before the watchdog fires
  self:assert_match("ok 1 %- Hang%.test_quick", out)
end

function T:test_a_test_that_suspends_too_long_fails_alone_and_the_run_goes_on()
  local out, ok = run_file([[
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local C = test.Case("Slow")
function C:test_a_waits() reactor.sleep(30) end
function C:test_b_runs_after() self:assert_true(true) end
return require("hecate.core").finalise(C)
]])
  self:assert_false(ok, out)
  self:assert_match("not ok 1 %- Slow%.test_a_waits", out)
  self:assert_match("ok 2 %- Slow%.test_b_runs_after", out)
  self:assert_match("timeout of 1 s", out)
end

function T:test_a_passing_file_is_not_affected()
  local out, ok = run_file([[
local test = require("hecate.test")
local C = test.Case("Fine")
function C:test_a() self:assert_true(true) end
return require("hecate.core").finalise(C)
]])
  self:assert_true(ok, out)
  self:assert_match("ok 1 %- Fine%.test_a", out)
end

return require("hecate.core").finalise(T)
