local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local support = {
  run_virtual = function(fn, ...) return reactor.Reactor({ clock = "virtual" }):run(fn, ...) end,
}
local T = test.Case("ReactorTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

function T:test_run_returns_the_results_of_the_main_function()
  local a, b = reactor.run(function(x, y) return x, y end, 1, 2)
  self:assert_equal(1, a)
  self:assert_equal(2, b)
end

function T:test_run_raises_the_error_of_the_main_function()
  local err = self:assert_error(function() reactor.run(function() error(core.ValidationError("main")) end) end)
  self:assert_true(core.is_instance_of(err, core.ValidationError))
end

function T:test_real_clock_sleep_takes_real_time()
  local elapsed = reactor.run(function()
    local start = reactor.now()
    reactor.sleep(0.05)
    return reactor.now() - start
  end)
  self:assert_true(elapsed >= 0.045, "elapsed " .. elapsed)
  self:assert_true(elapsed < 1, "elapsed " .. elapsed)
end

function T:test_real_clock_runs_sleepers_concurrently()
  local elapsed = reactor.run(function()
    local start = reactor.now()
    local futures = {}
    for i = 1, 50 do futures[i] = reactor.fork(reactor.sleep, 0.05) end
    reactor.join(table.unpack(futures))
    return reactor.now() - start
  end)
  self:assert_true(elapsed < 0.5, "elapsed " .. elapsed)
end

function T:test_real_clock_deadline()
  local ok, err = pcall(reactor.run, function() reactor.deadline(0.03, reactor.sleep, 5) end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
end

function T:test_no_libuv_handle_and_no_coroutine_leaks()
  local before = reactor.Reactor.open_handles()
  local instance = reactor.Reactor()
  instance:run(function()
    reactor.scope(function()
      for _ = 1, 20 do reactor.fork(reactor.sleep, 0.001) end
      pcall(reactor.deadline, 0.005, reactor.sleep, 1)
    end)
  end)
  self:assert_equal(0, instance:live_coroutines())
  self:assert_equal(before, reactor.Reactor.open_handles())
end

function T:test_deadlock_is_reported_and_pending_closes_run()
  local closed = false
  local instance = reactor.Reactor({ clock = "virtual" })
  local err = self:assert_error(function()
    instance:run(function()
      local guard <close> = setmetatable({}, { __close = function() closed = true end }) -- hecate: test-only
      local waiting
      waiting = reactor.fork(function() return waiting:value() end)
      return waiting:value()
    end)
  end)
  self:assert_true(core.is_instance_of(err, core.Error))
  self:assert_true(err.message:find("reactor.run: deadlock", 1, true) == 1, err.message)
  self:assert_true(closed)
  self:assert_equal(0, instance:live_coroutines())
end

function T:test_a_close_handler_can_use_the_reactor_while_the_run_is_torn_down()
  local seen_now
  local instance = reactor.Reactor({ clock = "virtual" })
  local err = self:assert_error(function()
    instance:run(function()
      local guard <close> = setmetatable({}, { -- hecate: test-only
        __close = function() seen_now = reactor.now() end,
      })
      local waiting
      waiting = reactor.fork(function() return waiting:value() end)
      return waiting:value()
    end)
  end)
  self:assert_true(err.message:find("reactor.run: deadlock", 1, true) == 1, err.message)
  self:assert_equal(0, seen_now)
end

function T:test_an_error_raised_by_a_close_handler_during_teardown_is_reported()
  local instance = reactor.Reactor({ clock = "virtual" })
  local err = self:assert_error(function()
    instance:run(function()
      local guard <close> = setmetatable({}, { -- hecate: test-only
        __close = function() error("close failed", 0) end,
      })
      local waiting
      waiting = reactor.fork(function() return waiting:value() end)
      return waiting:value()
    end)
  end)
  self:assert_true(err.message:find("reactor.run: deadlock", 1, true) == 1, err.message)
  self:assert_equal(1, #err.context.close_errors)
  self:assert_equal("close failed", err.context.close_errors[1])
  self:assert_equal(0, instance:live_coroutines())
end

function T:test_a_close_handler_that_forks_during_teardown_fails_cleanly()
  local forked, fork_error
  local instance = reactor.Reactor({ clock = "virtual" })
  local err = self:assert_error(function()
    instance:run(function()
      reactor.scope(function(scope)
        local guard <close> = setmetatable({}, { -- hecate: test-only
          __close = function() forked, fork_error = pcall(scope.fork, scope, function() end) end,
        })
        for _ = 1, 30 do -- many entries: an insertion during the traversal would be visible
          local waiting
          waiting = scope:fork(function() return waiting:value() end)
        end
        local waiting
        waiting = scope:fork(function() return waiting:value() end)
        return waiting:value()
      end)
    end)
  end)
  self:assert_true(err.message:find("reactor.run: deadlock", 1, true) == 1, err.message)
  self:assert_false(forked)
  self:assert_true(core.is_instance_of(fork_error, core.StateError), tostring(fork_error))
  self:assert_equal(0, instance:live_coroutines())
  self:assert_equal("ok", instance:run(function() return "ok" end)) -- the reactor is not left "running"
end

function T:test_nested_run_is_rejected()
  reactor.run(function()
    local err = self:assert_error(function() reactor.run(function() end) end)
    self:assert_true(core.is_instance_of(err, core.StateError), tostring(err))
  end)
end

function T:test_now_without_a_running_reactor_is_a_state_error()
  local err = self:assert_error(function() reactor.now() end)
  self:assert_true(core.is_instance_of(err, core.StateError), tostring(err))
end

function T:test_a_reactor_is_usable_again_after_a_failed_run()
  pcall(reactor.run, function() error("first", 0) end)
  self:assert_equal("ok", reactor.run(function() return "ok" end))
end

function T:test_invalid_clock_is_rejected()
  ---@diagnostic disable-next-line: assign-type-mismatch  -- intentionally invalid
  local err = self:assert_error(function() reactor.Reactor({ clock = "wall" }) end)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

function T:test_stress_ten_thousand_concurrent_coroutines_virtual()
  local total = support.run_virtual(function()
    local futures = {}
    for i = 1, 10000 do
      futures[i] = reactor.fork(function() reactor.sleep(i % 10); return 1 end)
    end
    local sum = 0
    for i = 1, #futures do sum = sum + futures[i]:value() end
    return sum
  end)
  self:assert_equal(10000, total)
end

function T:test_stress_ten_thousand_concurrent_coroutines_real_clock()
  local total = reactor.run(function()
    local count = 0
    reactor.scope(function()
      for _ = 1, 10000 do
        reactor.fork(function() reactor.sleep(0.01); count = count + 1 end)
      end
    end)
    return count
  end)
  self:assert_equal(10000, total)
end

return require("hecate.core").finalise(T)
