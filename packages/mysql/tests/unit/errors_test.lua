-- Server errors become `hecate.sql` errors by code and SQLSTATE, and never carry row data (OQ-111).
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local errors = require("hecate.mysql.errors")
local T = test.Case("MysqlErrorsTest")

local function from(code, sqlstate, message) return errors.from_err({ code = code, sqlstate = sqlstate, message = message or "x" }) end

function T:test_the_class_comes_from_the_sqlstate_and_the_code()
  self:assert_true(core.is_instance_of(from(1064, "42000"), sql.SyntaxError))
  self:assert_true(core.is_instance_of(from(1146, "42S02"), sql.SyntaxError))
  self:assert_true(core.is_instance_of(from(1213, "40001"), sql.DeadlockDetectedError))
  self:assert_true(core.is_instance_of(from(1205, "HY000"), sql.DatabaseError))
  self:assert_true(core.is_instance_of(from(2013, "08S01"), sql.ConnectionError))
  self:assert_true(core.is_instance_of(from(1040, nil, "Too many connections"), sql.ConnectionError))
  self:assert_true(core.is_instance_of(from(9999, nil), sql.DatabaseError))
end

function T:test_integrity_violations_are_told_apart_by_code()
  local cases = { [1062] = "unique", [1452] = "foreign_key", [1451] = "foreign_key", [1048] = "not_null", [3819] = "check" }
  for code, kind in pairs(cases) do
    local err = from(code, "23000")
    self:assert_true(core.is_instance_of(err, sql.IntegrityViolationError))
    self:assert_equal(kind, err.context.kind)
    self:assert_equal("23000", err.context.sqlstate)
    self:assert_equal(code, err.context.native_code)
  end
end

function T:test_rejected_credentials_are_an_authentication_error()
  local err = from(1045, "28000", "Access denied for user 'bob'@'h' (using password: YES)")
  self:assert_true(core.is_instance_of(err, errors.AuthenticationError))
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal("rejected", err.context.reason)
end

function T:test_messages_that_quote_a_value_name_the_condition_only()
  local err = from(1062, "23000", "Duplicate entry 'ada@example.org' for key 'users.email'")
  self:assert_nil(err.message:find("ada@example.org", 1, true))
  self:assert_match("duplicate entry", err.message)
  local data = from(1406, "22001", "Data too long for column 'name' at row 1")
  self:assert_match("data too long", data.message)
end

function T:test_server_text_is_cleaned_and_capped()
  local err = from(1064, "42000", "bad\27[31m\nsyntax" .. string.rep("x", 2000))
  self:assert_nil(err.message:find("%c"))
  self:assert_true(#err.message < 700)
end

return T
