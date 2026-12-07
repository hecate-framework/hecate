local test = require("hecate.test")
local core = require("hecate.core")
local sandbox = require("hecate.core.sandbox")
local T = test.Case("SandboxTest")

function T:test_it_is_exported_by_the_core_module()
  self:assert_equal(sandbox, core.sandbox)
end

function T:test_the_instruction_hook_ends_a_loop()
  local ok, message = sandbox.run(function() while true do end end, { instructions = 10000 })
  self:assert_false(ok)
  self:assert_equal("instruction limit", message)
end

function T:test_the_memory_hook_ends_a_runaway_allocation()
  local ok, message = sandbox.run(function()
    local held = {}
    for index = 1, 100000000 do held[index] = { index, index } end
    return held
  end, { kilobytes = 2048, instructions = 1000000000 })
  self:assert_false(ok)
  self:assert_equal("memory limit", message)
end

function T:test_it_returns_values_and_errors()
  local ok, value = sandbox.run(function() return { 1, 2 } end)
  self:assert_true(ok)
  self:assert_equal(2, value[2])
  ok, value = sandbox.run(function() error("boom", 0) end)
  self:assert_false(ok)
  self:assert_equal("boom", value)
  ok, value = sandbox.run(function() error({}) end)
  self:assert_false(ok)
  self:assert_equal("string", type(value))
end

function T:test_a_chunk_that_yields_is_refused()
  local ok, message = sandbox.run(function() coroutine.yield(1) end)
  self:assert_false(ok)
  self:assert_equal("the chunk yielded", message)
end

function T:test_the_default_limits_are_public()
  self:assert_equal("number", type(sandbox.INSTRUCTIONS))
  self:assert_equal("number", type(sandbox.KILOBYTES))
end

return require("hecate.core").finalise(T)
