-- Safe content (OQ-111, Phase 4 gate): a canary secret goes through a bound parameter, a database error, a pool and
-- the statement log of a real connection, and none of the output may hold it.
local test = require("hecate.test")
local log = require("hecate.log")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

local CANARY <const> = "CANARY-7f3a9c"

local T = test.Case("SqliteSafeContentCanaryTest")

-- Everything a caller could print of an error: its text, its message and its context.
local function rendered(err)
  local parts = { tostring(err), tostring(err.message) }
  for key, value in pairs(err.context or {}) do parts[#parts + 1] = tostring(key) .. "=" .. tostring(value) end
  return table.concat(parts, " ")
end

local function records_text(sink)
  local parts = {}
  for _, record in ipairs(sink:records()) do
    parts[#parts + 1] = record.message
    for key, value in pairs(record.fields or {}) do parts[#parts + 1] = tostring(key) .. "=" .. tostring(value) end
  end
  return table.concat(parts, " ")
end

function T:test_a_bound_parameter_reaches_neither_the_statement_log_nor_the_error()
  local sink = log.MemorySink()
  local logger = log.Logger({ sinks = { sink }, severity = "debug" })
  local instrumentation = sql.Instrumentation({ logger = logger, slow_threshold = 1e-9 })
  local connection <close> = sqlite.connect("sqlite://:memory:", { instrumentation = instrumentation })
  connection:execute("create table t (a text unique)")
  local insert = "insert into t values (?)"
  connection:execute(insert, { CANARY })
  local err = self:assert_error(function() connection:execute(insert, { CANARY }) end, { class = sql.IntegrityViolationError })
  self:assert_equal(nil, rendered(err):find(CANARY, 1, true))
  local logged = records_text(sink)
  self:assert_not_equal(nil, logged:find("sql.query", 1, true))
  self:assert_equal(nil, logged:find(CANARY, 1, true))
end

function T:test_a_pool_timeout_does_not_carry_the_connection_url()
  local pool = sql.Pool({
    driver = sqlite.Driver(), url = "sqlite:///tmp/" .. CANARY .. ".db", max_size = 1, acquire_timeout = 0.01,
  })
  -- No connection of this URL is opened: the only slot is taken by hand.
  local permit = pool._slots:acquire() ---@diagnostic disable-line: invisible
  local err = self:assert_error(function() pool:acquire() end,
    { class = sql.PoolTimeoutError })
  permit:release()
  pool:close()
  self:assert_equal(nil, rendered(err):find(CANARY, 1, true))
end

return T
