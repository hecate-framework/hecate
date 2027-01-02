---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields
local test = require("hecate.test")
local core = require("hecate.core")
local security = require("hecate.security")
local T = test.Case("PrincipalTest")

function T:test_a_principal_has_a_subject_scopes_and_claims()
  local principal = security.Principal({ subject = "ada", scopes = { "read" }, claims = { team = "core" } })
  self:assert_equal("ada", principal.subject)
  self:assert_true(principal:has_scope("read"))
  self:assert_false(principal:has_scope("write"))
  self:assert_equal("core", principal.claims.team)
end

function T:test_scopes_and_claims_default_to_empty()
  local principal = security.Principal({ subject = "ada" })
  self:assert_equal(0, #principal.scopes)
  self:assert_nil(next(principal.claims))
end

function T:test_the_scopes_are_copied()
  local scopes = { "read" }
  local principal = security.Principal({ subject = "ada", scopes = scopes })
  scopes[2] = "admin"
  self:assert_false(principal:has_scope("admin"))
end

function T:test_invalid_fields_are_refused()
  for _, fields in ipairs({
    {}, { subject = "" }, { subject = 1 }, { subject = "a", scopes = "read" }, { subject = "a", scopes = { 1 } },
    { subject = "a", claims = "x" }, { subject = "a", role = "x" },
  }) do
    self:assert_error(function() security.Principal(fields) end, core.ArgumentError)
  end
  self:assert_error(function() security.Principal("ada") end, core.ArgumentError)
end

return T
