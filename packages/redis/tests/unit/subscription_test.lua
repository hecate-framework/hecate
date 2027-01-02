-- A subscription over a scripted stream: how its messages are read when the transport splits them.
local test = require("hecate.test")
local reactor = require("hecate.reactor")
local redis = require("hecate.redis")
local T = test.Case("RedisSubscriptionTest")

-- A stream that yields on every read and delivers `wire` one byte at a time.
local function dripping(wire)
  local index = 0
  return {
    read = function()
      reactor.sleep(0)
      index = index + 1
      if index > #wire then return nil end
      return wire:sub(index, index)
    end,
    write = function() end,
    close = function() end,
    is_closed = function() return false end,
  }
end

local function message(payload) return ">3\r\n+message\r\n+news\r\n+" .. payload .. "\r\n" end

function T:test_two_computations_waiting_on_one_subscription_each_get_a_whole_message()
  local connection = redis.Connection(dripping(message("first") .. message("second")), { protocol = 3 })
  local subscription <close> = connection:subscribe({ "news" })
  local one = reactor.fork(function() return subscription:next() end)
  local two = reactor.fork(function() return subscription:next() end)
  local payloads = { reactor.join(one).payload, reactor.join(two).payload }
  table.sort(payloads)
  self:assert_equal("first", payloads[1])
  self:assert_equal("second", payloads[2])
end

return T
