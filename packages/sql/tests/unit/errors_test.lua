local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlErrorsTest")

function T:test_every_class_descends_from_database_error_and_has_a_full_name_code()
  for _, name in ipairs({ "ConnectionError", "IntegrityViolationError", "SerializationFailureError",
    "DeadlockDetectedError", "SyntaxError", "PoolTimeoutError", "InvalidUrlError", "TransactionError" }) do
    local class = sql[name]
    self:assert_true(class ~= nil, name)
    local err = class("x")
    self:assert_true(core.is_instance_of(err, sql.DatabaseError), name)
    self:assert_true(core.is_instance_of(err, core.Error), name)
    self:assert_equal("hecate.sql." .. name, err.code)
  end
end

function T:test_from_sqlstate_picks_the_class_and_keeps_the_native_fields()
  local cases = {
    { "23505", sql.IntegrityViolationError, "unique" },
    { "23503", sql.IntegrityViolationError, "foreign_key" },
    { "23502", sql.IntegrityViolationError, "not_null" },
    { "23514", sql.IntegrityViolationError, "check" },
    { "23000", sql.IntegrityViolationError, nil },
    { "40001", sql.SerializationFailureError },
    { "40P01", sql.DeadlockDetectedError },
    { "42601", sql.SyntaxError },
    { "08006", sql.ConnectionError },
    { "XX000", sql.DatabaseError },
  }
  for _, case in ipairs(cases) do
    local err = sql.error_from_sqlstate(case[1], { message = "boom", native_code = 7 })
    self:assert_true(core.is_instance_of(err, case[2]), case[1])
    self:assert_equal(case[1], err.context.sqlstate)
    self:assert_equal(7, err.context.native_code)
    self:assert_equal("boom", err.message)
    self:assert_equal(case[3], err.context.kind, case[1])
  end
end

function T:test_a_missing_sqlstate_gives_a_plain_database_error()
  local err = sql.error_from_sqlstate(nil, { message = "m" })
  self:assert_equal("hecate.sql.DatabaseError", err.code)
end

return core.finalise(T)
