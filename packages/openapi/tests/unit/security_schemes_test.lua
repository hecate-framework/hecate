---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields
local test = require("hecate.test")
local core = require("hecate.core")
local openapi = require("hecate.openapi")
local T = test.Case("SecuritySchemesTest")

local INFO = { title = "Orders", version = "1.0.0" }

local function build(security_schemes, requirements)
  return openapi.build({ info = INFO, security_schemes = security_schemes, routes = {
    { method = "GET", path = "/orders", name = "orders", responses = { [200] = true }, security = requirements },
  } })
end

function T:test_the_declared_schemes_become_components()
  local document = build({
    bearer = { type = "http", scheme = "bearer", bearerFormat = "JWT" },
    session = { type = "apiKey", ["in"] = "cookie", name = "__Host-session", description = "The session." },
  }, { { bearer = {} }, { session = {} } })
  self:assert_equal("bearer", document.components.securitySchemes.bearer.scheme)
  self:assert_equal("__Host-session", document.components.securitySchemes.session.name)
  self:assert_not_nil(document.components.schemas)
  self:assert_equal(2, #document.paths["/orders"].get.security)
end

function T:test_without_schemes_a_requirement_is_kept_as_declared()
  local document = build(nil, { { anything = { "read" } } })
  self:assert_nil(document.components.securitySchemes)
  self:assert_not_nil(document.paths["/orders"].get.security[1].anything)
end

function T:test_a_requirement_that_names_an_undeclared_scheme_is_refused()
  local err = self:assert_error(function()
    build({ bearer = { type = "http", scheme = "bearer" } }, { { bearre = {} } })
  end, core.ArgumentError)
  self:assert_match("bearre", tostring(err))
end

function T:test_an_invalid_scheme_is_refused()
  for _, schemes in ipairs({
    "bearer",
    { ["a b"] = { type = "http", scheme = "bearer" } },
    { s = "bearer" },
    { s = { type = "cookie" } },
    { s = { type = "http" } },
    { s = { type = "apiKey", name = "k" } },
    { s = { type = "apiKey", ["in"] = "body", name = "k" } },
    { s = { type = "oauth2" } },
    { s = { type = "openIdConnect" } },
    { s = { type = "http", scheme = "bearer", name = "k" } },
  }) do
    self:assert_error(function() build(schemes) end, core.ArgumentError)
  end
end

return T
