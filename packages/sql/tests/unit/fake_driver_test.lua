local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlFakeDriverTest")

sql.conformance.add(T, { make_driver = function() return sql.FakeDriver() end, target = "fake://" })

function T:test_statements_are_recorded_with_bound_parameters()
  local driver = sql.FakeDriver()
  local connection = driver:connect("x")
  connection:query("SELECT * FROM t WHERE a = $1", { "x'; DROP TABLE t" })
  self:assert_equal(connection.statements[1].text, "SELECT * FROM t WHERE a = $1")
  self:assert_equal(connection.statements[1].parameters[1], "x'; DROP TABLE t")
end

function T:test_scripted_responses_are_returned_or_raised()
  local driver = sql.FakeDriver()
  driver:respond("^SELECT 1", sql.ResultSet({ columns = { { name = "n" } }, rows = { { 1 } } }))
  driver:respond("^BAD", sql.SyntaxError("bad"))
  local connection = driver:connect("x")
  self:assert_equal(connection:query("SELECT 1"):scalar(), 1)
  local ok, err = pcall(connection.query, connection, "BAD")
  self:assert_true(not ok and core.is_instance_of(err, sql.SyntaxError))
end

function T:test_reset_rolls_back_an_open_transaction()
  local connection = sql.FakeDriver():connect("x")
  sql.transaction(connection, function() end)
  connection:reset()
  self:assert_equal(connection.statements[#connection.statements].text, "COMMIT")
  self:assert_equal(connection.resets, 1)
end

function T:test_a_failing_driver_raises_a_connection_error()
  local ok, err = pcall(function() return sql.FakeDriver({ fail_connect = true }):connect("x") end)
  self:assert_true(not ok and core.is_instance_of(err, sql.ConnectionError))
end

return core.finalise(T)
