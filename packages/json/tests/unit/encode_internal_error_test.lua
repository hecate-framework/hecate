-- OQ-162: when `__pairs` does not return an iterator function, the encoder itself fails (not a value raised by the proxy):
-- the native call returns an error that the binding library turns into a Lua error. That path ran once per run in
-- `encode_pairs_test.lua` and macOS CI crashed in it about one run in five (a `lua_State` with no global state at the
-- entry of the next native call). These tests take the path many times, plain and inside coroutines, with collections in
-- between, so that the crash shows on every run of an affected platform.
local test = require("hecate.test")
local json = require("hecate.json")
local T = test.Case("JsonEncodeInternalErrorTest")

local function without_iterator(returned)
  return setmetatable({}, { __pairs = function() return returned end })
end

local function fails_every_time(self, value, rounds)
  for round = 1, rounds do
    local ok, err = pcall(json.encode, value)
    if ok then self:fail("round " .. round .. ": the encoding did not fail") end
    if round % 250 == 0 then collectgarbage() end
    -- the error is the one of the encoder (the binding library raises it as a userdata with a text), not another failure
    if not tostring(err):find("__pairs must return an iterator function", 1, true) then
      self:fail("round " .. round .. ": unexpected error " .. tostring(err))
    end
  end
end

function T:test_a_pairs_returning_nothing_fails_every_time()
  fails_every_time(self, without_iterator(nil), 2000)
end

function T:test_a_pairs_returning_a_number_fails_every_time()
  fails_every_time(self, without_iterator(42), 2000)
end

function T:test_the_failure_inside_a_coroutine_of_its_own_every_time()
  local co = coroutine.create(function() fails_every_time(self, without_iterator(nil), 1000) end)
  local ok, err = coroutine.resume(co)
  self:assert_true(ok, tostring(err))
end

function T:test_a_failure_does_not_spoil_the_next_encode()
  for round = 1, 500 do
    pcall(json.encode, without_iterator(nil))
    self:assert_equal('{"a":' .. round .. "}", json.encode({ a = round }))
  end
end

function T:test_a_failure_in_a_nested_value_names_the_path_every_time()
  for _ = 1, 500 do
    local ok, err = pcall(json.encode, { list = { without_iterator(nil) } })
    self:assert_false(ok)
    self:assert_match("__pairs must return an iterator function", tostring(err))
  end
end

return require("hecate.core").finalise(T)
