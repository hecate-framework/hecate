local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local log = require("hecate.log")
local sql = require("hecate.sql")
local T = test.Case("SqlInstrumentationTest")

local function run(fn) return fn() end -- each test already runs in a reactor

function T:test_a_statement_is_logged_and_counted()
  local sink = log.MemorySink()
  local logger = log.Logger({ sinks = { sink }, severity = "debug" })
  run(function()
    local inst = sql.Instrumentation({ logger = logger })
    local a, b = inst:measure("SELECT 1", function(x) return x, "y" end, 7)
    self:assert_equal(a, 7)
    self:assert_equal(b, "y")
    self:assert_equal(inst:stats().count, 1)
  end)
  local records = sink:records()
  self:assert_equal(#records, 1)
  self:assert_equal(records[1].message, "sql.query")
  self:assert_equal(records[1].fields.statement, "SELECT 1")
end

function T:test_a_slow_statement_warns()
  local sink = log.MemorySink()
  local logger = log.Logger({ sinks = { sink }, severity = "debug" })
  local seen
  run(function()
    local inst = sql.Instrumentation({ logger = logger, slow_threshold = 0.02, on_query = function(e) seen = e end })
    inst:measure("SELECT pg_sleep(1)", function() reactor.sleep(0.05) end)
    self:assert_equal(inst:stats().slow, 1)
  end)
  self:assert_equal(#sink:records(), 2)
  self:assert_equal(sink:records()[2].message, "sql.slow_query")
  self:assert_true(seen.slow and seen.ok)
  self:assert_true(seen.duration >= 0.02)
end

function T:test_a_failure_is_counted_and_raised_unchanged()
  local failure = core.Error("nope")
  run(function()
    local inst = sql.Instrumentation()
    local ok, err = pcall(inst.measure, inst, "BAD", function() error(failure, 0) end)
    self:assert_true(not ok and err == failure)
    self:assert_equal(inst:stats().errors, 1)
  end)
end

function T:test_parameters_are_never_logged_and_a_failing_hook_is_ignored()
  local sink = log.MemorySink()
  run(function()
    local inst = sql.Instrumentation({ logger = log.Logger({ sinks = { sink }, severity = "debug" }),
      on_query = function() error("hook") end })
    inst:measure("SELECT ?", function() end)
  end)
  for key in pairs(sink:records()[1].fields) do self:assert_true(key ~= "parameters") end
end

function T:test_a_negative_threshold_is_refused()
  self:assert_error(function() sql.Instrumentation({ slow_threshold = -1 }) end)
end

function T:test_a_driver_connection_warns_of_a_slow_statement_without_its_text()
  local sink = log.MemorySink()
  local logger = log.Logger({ sinks = { sink } })
  local inst = assert(sql.Instrumentation.of_connection(nil, logger))
  inst:measure("SELECT 'secret'", function() reactor.sleep(1.05) end)
  self:assert_equal(1, #sink:records())
  self:assert_equal("sql.slow_query", sink:records()[1].message)
  self:assert_true(sink:records()[1].fields.duration_ms >= 1000)
  self:assert_true(sink:records()[1].fields.statement == nil)
end

function T:test_a_slow_query_warning_holds_the_text_when_debug_is_enabled()
  local sink = log.MemorySink()
  local logger = log.Logger({ sinks = { sink }, severity = "debug" })
  local inst = sql.Instrumentation({ logger = logger, slow_threshold = 0.02 })
  inst:measure("SELECT 1", function() reactor.sleep(0.05) end)
  self:assert_equal("SELECT 1", sink:records()[2].fields.statement)
end

function T:test_a_long_statement_is_cut_and_a_failing_logger_fails_nothing()
  local sink = log.MemorySink()
  local inst = sql.Instrumentation({ logger = log.Logger({ sinks = { sink }, severity = "debug" }) })
  inst:measure("SELECT " .. ("x"):rep(10000), function() end)
  self:assert_true(#sink:records()[1].fields.statement < 4200)
  local broken = sql.Instrumentation({ logger = { log = function() error("no") end } --[[@as any]] })
  self:assert_equal(7, broken:measure("SELECT 1", function() return 7 end))
end

return core.finalise(T)
