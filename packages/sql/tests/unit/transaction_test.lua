local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local T = test.Case("SqlTransactionTest")

local function fake()
  local connection = { log = {} }
  function connection:execute(text) self.log[#self.log + 1] = text end
  return connection
end

function T:test_commit_when_the_function_returns()
  local c = fake()
  local a = sql.transaction(c, function() return 1 end)
  self:assert_equal(a, 1)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|COMMIT")
end

function T:test_rollback_and_reraise_when_the_function_fails()
  local c = fake()
  local failure = core.Error("boom")
  local ok, err = pcall(sql.transaction, c, function() error(failure, 0) end)
  self:assert_true(not ok)
  self:assert_true(err == failure)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|ROLLBACK")
end

function T:test_explicit_rollback()
  local c = fake()
  sql.transaction(c, function(tx) tx:rollback() end)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|ROLLBACK")
end

function T:test_a_finished_transaction_refuses_a_second_decision()
  local c = fake()
  local err
  sql.transaction(c, function(tx)
    tx:commit()
    local ok, e = pcall(tx.rollback, tx)
    err = ok and nil or e
  end)
  self:assert_true(err ~= nil and err.code == "hecate.sql.TransactionError")
end

function T:test_nested_calls_use_savepoints_and_rollback_only_the_inner_part()
  local c = fake()
  sql.transaction(c, function()
    pcall(sql.transaction, c, function() error("inner", 0) end)
    sql.transaction(c, function() end)
  end)
  self:assert_equal(table.concat(c.log, "|"),
    "BEGIN|SAVEPOINT hecate_sp_2|ROLLBACK TO SAVEPOINT hecate_sp_2|RELEASE SAVEPOINT hecate_sp_2"
    .. "|SAVEPOINT hecate_sp_3|RELEASE SAVEPOINT hecate_sp_3|COMMIT")
end

function T:test_the_depth_is_restored_after_a_failure()
  local c = fake()
  pcall(sql.transaction, c, function() error("x", 0) end)
  sql.transaction(c, function(tx) self:assert_equal(tx.depth, 1) end)
  self:assert_equal(c.log[3], "BEGIN")
end

function T:test_isolation_and_read_only()
  local c = fake()
  sql.transaction(c, function(tx)
    self:assert_true(tx.read_only)
    self:assert_equal(tx.isolation, "serializable")
  end, { isolation = "serializable", read_only = true })
  self:assert_equal(c.log[1], "BEGIN ISOLATION LEVEL SERIALIZABLE, READ ONLY")
end

function T:test_unknown_isolation_is_an_argument_error()
  ---@type any
  local options = { isolation = "chaos" }
  ---@type boolean, any
  local ok, err = pcall(sql.transaction, fake(), function() end, options)
  self:assert_true(not ok)
  self:assert_equal(err.code, "hecate.core.ArgumentError")
end

function T:test_savepoints_by_name()
  local c = fake()
  sql.transaction(c, function(tx)
    local back = tx:savepoint("before_x")
    back()
    self:assert_error(function() tx:savepoint("bad name; DROP") end)
  end)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|SAVEPOINT before_x|ROLLBACK TO SAVEPOINT before_x|COMMIT")
end

function T:test_a_failing_commit_is_raised_after_the_depth_is_restored()
  local c = fake()
  function c:execute(text)
    if text == "COMMIT" then error(core.Error("commit failed"), 0) end
    self.log[#self.log + 1] = text
  end
  self:assert_error(function() sql.transaction(c, function() end) end)
  sql.transaction(fake(), function(tx) self:assert_equal(tx.depth, 1) end)
end

local function failing_once(refused)
  local connection = fake()
  function connection:execute(text)
    self.log[#self.log + 1] = text
    if text == refused then error(core.Error("refused"), 0) end
  end
  return connection
end

function T:test_a_failed_commit_is_rolled_back()
  -- SQLite keeps the transaction open when a deferred constraint refuses the COMMIT
  local c = failing_once("COMMIT")
  self:assert_error(function() sql.transaction(c, function() end) end)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|COMMIT|ROLLBACK")
end

function T:test_a_failed_release_rolls_back_to_the_savepoint()
  local c = failing_once("RELEASE SAVEPOINT hecate_sp_2")
  sql.transaction(c, function()
    self:assert_error(function() sql.transaction(c, function() end) end)
  end)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|SAVEPOINT hecate_sp_2|RELEASE SAVEPOINT hecate_sp_2|"
    .. "ROLLBACK TO SAVEPOINT hecate_sp_2|RELEASE SAVEPOINT hecate_sp_2|COMMIT")
end

function T:test_the_rollback_of_a_cancelled_transaction_completes()
  local c = fake()
  function c:execute(text)
    reactor.sleep(0.01) -- a statement suspends
    self.log[#self.log + 1] = text
  end
  pcall(reactor.deadline, 0.05, function()
    sql.transaction(c, function() reactor.sleep(1) end)
  end)
  self:assert_equal(table.concat(c.log, "|"), "BEGIN|ROLLBACK")
end

return core.finalise(T)
