local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local T = test.Case("SqlPoolTest")

---@return any
local function driver()
  ---@type any
  local d = { made = {} }
  function d:connect()
    local c = { open = true, resets = 0, healthy = true }
    function c:close() self.open = false end
    function c:reset() self.resets = self.resets + 1 end
    function c:ping() return self.healthy end
    self.made[#self.made + 1] = c
    return c
  end
  function d:descriptor() return { dialect = "fake" } end
  return d
end

function T:test_a_released_connection_is_reset_and_reused()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "fake://", max_size = 2 })
  ---@type any
  local a = pool:acquire()
  pool:release(a)
  self:assert_equal(a.resets, 1)
  self:assert_true(pool:acquire() == a)
  self:assert_equal(#d.made, 1)
end

function T:test_acquire_times_out_when_the_pool_is_exhausted()
  local pool = sql.Pool({ driver = driver(), url = "x", max_size = 1, acquire_timeout = 0.05 })
  pool:acquire()
  local ok, err = pcall(pool.acquire, pool)
  ---@cast err any
  self:assert_true(not ok)
  self:assert_equal(err.code, "hecate.sql.PoolTimeoutError")
  self:assert_equal(pool:stats().waiting, 0)
end

function T:test_a_waiter_gets_the_connection_given_back()
  local pool = sql.Pool({ driver = driver(), url = "x", max_size = 1, acquire_timeout = 1 })
  local a = pool:acquire()
  local got
  reactor.scope(function(scope)
    scope:fork(function() got = pool:acquire() end)
    reactor.sleep(0.01)
    pool:release(a)
  end)
  self:assert_true(got == a)
end

function T:test_an_unhealthy_idle_connection_is_replaced()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x" })
  ---@type any
  local a = pool:acquire()
  pool:release(a)
  a.healthy = false
  local b = pool:acquire()
  self:assert_true(a ~= b)
  self:assert_true(not a.open)
end

function T:test_with_discards_after_a_non_database_failure_and_keeps_after_a_database_one()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x" })
  pcall(pool.with, pool, function() error("boom", 0) end)
  self:assert_true(not d.made[1].open)
  pcall(pool.with, pool, function() error(sql.SyntaxError("bad"), 0) end)
  self:assert_true(d.made[2].open)
  self:assert_equal(pool:stats().idle, 1)
  self:assert_equal(pool:with(function() return 7 end), 7)
end

function T:test_a_cancelled_user_does_not_leak_a_slot()
  local pool = sql.Pool({ driver = driver(), url = "x", max_size = 1 })
  pcall(reactor.deadline, 0.02, function()
    pool:with(function() reactor.sleep(1) return nil end)
    return nil
  end)
  self:assert_equal(pool:stats().lent, 0)
  pool:acquire()
end

function T:test_lifetime_and_idle_time()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x", max_idle_time = 0.01 })
  pool:release(pool:acquire())
  reactor.sleep(0.03)
  pool:acquire()
  self:assert_equal(#d.made, 2)
end

function T:test_close_closes_idle_and_refuses_acquire()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x" })
  pool:release(pool:acquire())
  pool:close()
  self:assert_true(not d.made[1].open)
  self:assert_error(function() return pool:acquire() end)
end

function T:test_bad_options_are_refused()
  self:assert_error(function() sql.Pool({ driver = driver(), url = "x", max_size = 0 }) end)
  ---@diagnostic disable-next-line: missing-fields
  self:assert_error(function() sql.Pool({}) end)
end

function T:test_a_waiter_of_a_closed_pool_opens_nothing()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x", max_size = 1, acquire_timeout = 1 })
  local a = pool:acquire()
  local ok, err
  reactor.scope(function(scope)
    scope:fork(function() ok, err = pcall(pool.acquire, pool) end)
    reactor.sleep(0.01)
    pool:close()
    pool:release(a)
  end)
  self:assert_equal(ok, false)
  self:assert_equal(err and err.code, "hecate.core.StateError")
  self:assert_equal(#d.made, 1)
end

function T:test_a_health_check_that_hangs_is_bounded()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x", acquire_timeout = 0.05,
    health_check = function() reactor.sleep(5) return true end })
  pool:release(pool:acquire())
  local started = reactor.now()
  pool:acquire()
  self:assert_true(reactor.now() - started < 1)
  self:assert_equal(#d.made, 2)
end

function T:test_a_cancellation_during_a_health_check_keeps_the_other_idle_connections()
  local d = driver()
  local pool = sql.Pool({ driver = d, url = "x", max_size = 3, health_check = function()
    -- as the drivers do, the check swallows what interrupts it
    return (pcall(reactor.sleep, 1))
  end })
  local a, b, c = pool:acquire(), pool:acquire(), pool:acquire()
  pool:release(a) pool:release(b) pool:release(c)
  pcall(reactor.deadline, 0.02, function() pool:acquire() return nil end)
  self:assert_equal(pool:stats().idle, 2)
  self:assert_equal(pool:stats().lent, 0)
end

function T:test_a_pool_holds_no_url_in_a_field()
  -- a logger that is given the pool writes its fields (CWE-532)
  local pool = sql.Pool({ driver = driver(), url = "postgresql://a:s3cret@h/db" })
  pool:release(pool:acquire())
  local seen = {}
  local function holds(value)
    if type(value) == "string" then return value:find("s3cret", 1, true) ~= nil end
    if type(value) ~= "table" or seen[value] then return false end
    seen[value] = true
    for key, item in pairs(value) do
      if holds(key) or holds(item) then return true end
    end
    return false
  end
  self:assert_equal(false, holds(pool))
end

return core.finalise(T)
