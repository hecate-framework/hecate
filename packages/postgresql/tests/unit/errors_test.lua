-- Server errors become `hecate.sql` errors by SQLSTATE, and never carry row data or parameter values (OQ-111).
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local errors = require("hecate.postgresql.errors")
local T = test.Case("PostgresqlErrorsTest")

local function response(fields)
  fields.severity = fields.severity or "ERROR"
  return errors.from_response(fields)
end

function T:test_the_class_comes_from_the_sqlstate()
  self:assert_true(core.is_instance_of(response({ sqlstate = "23505", message = "x" }), sql.IntegrityViolationError))
  self:assert_equal("unique", response({ sqlstate = "23505", message = "x" }).context.kind)
  self:assert_equal("foreign_key", response({ sqlstate = "23503", message = "x" }).context.kind)
  self:assert_equal("not_null", response({ sqlstate = "23502", message = "x" }).context.kind)
  self:assert_equal("check", response({ sqlstate = "23514", message = "x" }).context.kind)
  self:assert_true(core.is_instance_of(response({ sqlstate = "40001", message = "x" }), sql.SerializationFailureError))
  self:assert_true(core.is_instance_of(response({ sqlstate = "40P01", message = "x" }), sql.DeadlockDetectedError))
  self:assert_true(core.is_instance_of(response({ sqlstate = "42601", message = "x" }), sql.SyntaxError))
  self:assert_true(core.is_instance_of(response({ sqlstate = "08006", message = "x" }), sql.ConnectionError))
  self:assert_true(core.is_instance_of(response({ sqlstate = "XX000", message = "x" }), sql.DatabaseError))
  self:assert_true(core.is_instance_of(response({ message = "no sqlstate" }), sql.DatabaseError))
end

function T:test_the_sqlstate_and_the_native_code_are_in_the_context()
  local err = response({ sqlstate = "23505", message = "duplicate key value violates unique constraint \"users_email_key\"",
    constraint = "users_email_key", table = "users", schema = "public", position = "12" })
  self:assert_equal("23505", err.context.sqlstate)
  self:assert_equal("23505", err.context.native_code)
  self:assert_equal("users_email_key", err.context.constraint)
  self:assert_equal("users", err.context.table)
  self:assert_equal("public", err.context.schema)
  self:assert_equal(12, err.context.position)
  self:assert_equal("ERROR", err.context.severity)
  self:assert_match("duplicate key value violates unique constraint", err.message)
  self:assert_match("SQLSTATE 23505", err.message)
end

function T:test_detail_where_and_internal_query_are_dropped()
  local err = response({ sqlstate = "23505", message = "duplicate key", detail = "Key (email)=(ada@example.org) already exists.",
    where = "PL/pgSQL function f(text) line 3: value ada@example.org" })
  self:assert_nil(err.message:find("ada@example.org", 1, true))
  for _, value in pairs(err.context) do
    self:assert_nil(tostring(value):find("ada@example.org", 1, true))
  end
  self:assert_nil(err.context.detail)
  self:assert_nil(err.context.where)
end

function T:test_a_data_exception_names_its_condition_and_never_quotes_the_value()
  local err = response({ sqlstate = "22P02", message = 'invalid input syntax for type integer: "secret-value"',
    hint = "maybe secret-value" })
  self:assert_nil(err.message:find("secret-value", 1, true))
  self:assert_match("invalid text representation", err.message)
  self:assert_nil(err.context.hint)
  local unknown = response({ sqlstate = "22999", message = 'strange "secret-value"' })
  self:assert_nil(unknown.message:find("secret-value", 1, true))
end

function T:test_notices_are_reduced_to_safe_fields()
  local notice = errors.notice_of({ severity = "NOTICE", sqlstate = "22008", message = 'out of range: "2020-13-45"', detail = "d" })
  self:assert_nil(notice.message:find("2020", 1, true))
  self:assert_nil(notice.detail)
  local plain = errors.notice_of({ severity = "NOTICE", sqlstate = "00000", message = "relation exists, skipping", hint = "h" })
  self:assert_equal("relation exists, skipping", plain.message)
  self:assert_equal("h", plain.hint)
end

function T:test_a_failed_login_is_an_authentication_error()
  local err = response({ sqlstate = "28000", message = "no pg_hba.conf entry" })
  self:assert_equal("hecate.postgresql.AuthenticationError", err.code)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
end


function T:test_server_text_is_stripped_of_control_characters_and_capped()
  local err = response({ sqlstate = "42601", message = "bad\27[31m\0 text\n" .. string.rep("m", 1000), hint = "h\1int\r\n" .. string.rep("h", 1000) })
  self:assert_nil(err.message:find("[%c]"))
  self:assert_nil(err.context.hint:find("[%c]"))
  self:assert_true(#err.message <= 512 + 64)
  self:assert_true(#err.context.hint <= 512)
  local notice = errors.notice_of({ message = "a\27b" .. string.rep("n", 1000), hint = "c\0d" })
  self:assert_nil(notice.message:find("[%c]"))
  self:assert_true(#notice.message <= 512)
  self:assert_equal("cd", notice.hint)
end

return core.finalise(T)
