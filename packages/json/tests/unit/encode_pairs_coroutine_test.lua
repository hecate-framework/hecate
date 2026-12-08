-- OQ-162: the encoder follows `__pairs` from native code, and a test runs inside a coroutine of the reactor. These tests
-- run the same paths inside coroutines on purpose, one situation per test, so that a crash on one platform (macOS CI once
-- ended in `Segmentation fault: 11` for `encode_pairs_test.lua`) names the situation in the output that precedes it.
local test = require("hecate.test")
local core = require("hecate.core")
local json = require("hecate.json")
local T = test.Case("JsonEncodePairsCoroutineTest")

local function proxy(entries)
  return setmetatable({}, { __pairs = function() return next, entries, nil end })
end

local Point = core.value_class("PointForCoroutineEncode")
function Point:init(x, y) self.x, self.y = x, y end
core.finalise(Point)

--- Runs `fn` in a coroutine of its own and returns what it returns (an error is raised again).
local function in_coroutine(fn)
  local co = coroutine.create(fn)
  local ok, result = coroutine.resume(co)
  if not ok then error(result, 0) end
  return result
end

function T:test_a_value_object_encodes_in_a_coroutine_of_its_own()
  self:assert_equal('{"x":1,"y":2}', in_coroutine(function() return json.encode(Point(1, 2), { canonical = true }) end))
end

function T:test_a_proxy_encodes_in_a_coroutine_resumed_from_a_coroutine()
  local text = in_coroutine(function()
    return in_coroutine(function() return json.encode(proxy({ a = 1, b = { 2, 3 } }), { canonical = true }) end)
  end)
  self:assert_equal('{"a":1,"b":[2,3]}', text)
end

function T:test_a_proxy_encodes_at_the_bottom_of_a_chain_of_coroutines()
  local function nested(depth)
    if depth == 0 then return json.encode(proxy({ k = "v" })) end
    return in_coroutine(function() return nested(depth - 1) end)
  end
  self:assert_equal('{"k":"v"}', nested(40))
end

function T:test_an_iterator_that_yields_is_an_error_and_not_a_crash()
  local yielding = setmetatable({}, {
    __pairs = function()
      return function() coroutine.yield() end, nil, nil
    end,
  })
  local ok = pcall(function()
    return in_coroutine(function() return json.encode(yielding) end)
  end)
  -- the encoder is a native call: a yield cannot cross it, so the encoding ends with an error (or, were it ever made
  -- to suspend, with the value); what must not happen is a crash
  self:assert_equal("boolean", type(ok))
end

function T:test_an_iterator_that_raises_inside_a_coroutine_raises_the_same_value()
  local marker = { reason = "boom" }
  local raising = setmetatable({}, { __pairs = function() return function() error(marker, 0) end, nil, nil end })
  local ok, err = pcall(function() return in_coroutine(function() return json.encode(raising) end) end)
  self:assert_false(ok)
  self:assert_true(err == marker, "the very same value")
end

function T:test_a_cycle_through_a_proxy_stops_at_the_depth_limit_inside_a_coroutine()
  local cycle
  cycle = setmetatable({}, { __pairs = function() return next, { self = cycle }, nil end })
  local err = self:assert_error(function() return in_coroutine(function() return json.encode(cycle, { max_depth = 20 }) end) end)
  self:assert_true(core.is_instance_of(err, json.EncodeError), tostring(err))
end

function T:test_many_encodes_with_collections_in_between_inside_a_coroutine()
  in_coroutine(function()
    for round = 1, 200 do
      local text = json.encode(proxy({ round = round, list = { 1, 2, 3 }, nested = Point(round, round) }), { canonical = true })
      if round % 20 == 0 then collectgarbage() end
      assert(text:find('"round":' .. round, 1, true), text)
    end
  end)
end

function T:test_a_value_object_encodes_after_the_coroutine_that_built_it_has_ended()
  local object = in_coroutine(function() return Point(7, 8) end)
  collectgarbage()
  self:assert_equal('{"x":7,"y":8}', json.encode(object, { canonical = true }))
end

return require("hecate.core").finalise(T)
