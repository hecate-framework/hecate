local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlResultSetTest")

local function make()
  return sql.ResultSet({
    columns = { { name = "id", type = "int8" }, { name = "email", type = "text" } },
    rows = { { 1, "a@x" }, { 2, "b@x" } },
    affected = 2,
    last_insert_id = 9,
  })
end

function T:test_metadata_and_counts()
  local rs = make()
  self:assert_equal(2, rs:count())
  self:assert_equal(2, rs:affected())
  self:assert_equal(9, rs:last_insert_id())
  self:assert_equal("email", rs:columns()[2].name)
end

function T:test_iteration_yields_tuples_by_name_and_position()
  local seen = {}
  for row in make():rows() do seen[#seen + 1] = row.email .. row[1] end
  self:assert_equal({ "a@x1", "b@x2" }, seen)
end

function T:test_first_and_scalar()
  local rs = make()
  self:assert_equal("a@x", rs:first().email)
  self:assert_equal(1, rs:scalar())
  local empty = sql.ResultSet({ columns = { { name = "n" } }, rows = {} })
  self:assert_equal(nil, empty:first())
  self:assert_equal(nil, empty:scalar())
  self:assert_equal(0, empty:affected())
  self:assert_equal(nil, empty:last_insert_id())
end

function T:test_null_is_a_sentinel_distinct_from_nil()
  local rs = sql.ResultSet({ columns = { { name = "a" } }, rows = { { sql.NULL } } })
  self:assert_equal(sql.NULL, rs:first().a)
  self:assert_equal(sql.NULL, rs:scalar())
  self:assert_equal("NULL", tostring(sql.NULL))
  self:assert_true(sql.NULL ~= nil)
end

function T:test_ready_made_tuples_are_used_as_they_are()
  local tuple = { 1, "a@x", id = 1, email = "a@x" }
  local rs = sql.ResultSet({ columns = { { name = "id" }, { name = "email" } }, tuples = { tuple }, affected = 1 })
  self:assert_true(rs:first() == tuple)
  self:assert_equal(1, rs:count())
  self:assert_equal("a@x", rs:first().email)
  self:assert_equal(1, rs:affected())
end

function T:test_a_row_shorter_than_the_columns_is_an_argument_error()
  self:assert_true(core.is_instance_of(self:assert_error(function()
    sql.ResultSet({ columns = { { name = "a" }, { name = "b" } }, rows = { { 1 } } })
  end), core.ArgumentError))
end

return core.finalise(T)
