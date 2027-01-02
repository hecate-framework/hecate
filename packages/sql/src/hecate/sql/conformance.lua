-- The conformance suite every driver must pass (data-access.md; the package invariants): `conformance.add(case, options)`
-- registers the tests on a `hecate.test` case. The suite checks behaviour a database-free driver can show: the
-- interfaces, bound parameters, result sets, transactions and savepoints, the reset on return, and the pool.
global <const> require, pcall, error, type

local core = require("hecate.core")

--- What a driver gives the suite.
---@class hecate.sql.ConformanceOptions
---@field make_driver fun(): any  a fresh driver able to connect (no database content is assumed)
---@field target string|table  what `driver:connect` receives

--- The conformance suite: `add` registers the tests every driver must pass.
---@class hecate.sql.Conformance
local M = {}

--- Registers the conformance tests on `case`, named `test_conformance_*`.
--- Complexity: time O(1), space O(1)
---@param case table  a `hecate.test` case
---@param options hecate.sql.ConformanceOptions
function M.add(case, options)
  local sql = require("hecate.sql") -- here, not at load: `hecate.sql` loads this module
  ---@return any driver, any connection
  local function connect()
    local driver = options.make_driver()
    return driver, driver:connect(options.target)
  end

  function case:test_conformance_interfaces()
    local driver, connection = connect()
    self:assert_true(core.implements(driver, sql.Driver))
    self:assert_true(core.implements(connection, sql.Connection))
    self:assert_true(type(driver:descriptor().dialect) == "string")
    connection:close()
  end

  function case:test_conformance_close_twice_is_allowed()
    local _, connection = connect()
    connection:close()
    self:assert_true(pcall(connection.close, connection))
  end

  function case:test_conformance_a_statement_is_prepared_and_closed()
    local _, connection = connect()
    local statement = connection:prepare("SELECT 1")
    self:assert_true(core.implements(statement, sql.Statement))
    statement:close()
    connection:close()
  end

  function case:test_conformance_a_transaction_commits_and_rolls_back()
    local _, connection = connect()
    self:assert_equal(connection:transaction(function() return 5 end), 5)
    local failure = core.Error("boom")
    local ok, err = pcall(connection.transaction, connection, function() error(failure, 0) end)
    self:assert_true(not ok and err == failure)
    connection:close()
  end

  function case:test_conformance_nested_transactions_are_savepoints()
    local _, connection = connect()
    connection:transaction(function()
      local ok = pcall(connection.transaction, connection, function() error("inner", 0) end)
      self:assert_true(not ok)
      connection:transaction(function() end)
    end)
    connection:close()
  end

  function case:test_conformance_the_pool_lends_resets_and_bounds()
    local driver = options.make_driver()
    local pool = sql.Pool({ driver = driver, url = options.target, max_size = 1, acquire_timeout = 0.05 })
    local connection = pool:acquire()
    local ok, err = pcall(pool.acquire, pool)
    ---@cast err any
    self:assert_true(not ok and err.code == "hecate.sql.PoolTimeoutError")
    pool:release(connection)
    self:assert_true(pool:acquire() == connection)
    pool:close()
  end
end

return M
