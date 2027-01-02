---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields, undefined-field
-- Bearer token authentication against RFC 6750, through the application that serves the request.
local test = require("hecate.test")
local core = require("hecate.core")
local http = require("hecate.http")
local kernel = require("hecate.kernel")
local security = require("hecate.security")
local T = test.Case("BearerAuthenticationTest")

local SECRET = "s3cr3t-token.value"

local function verify(token)
  if token == SECRET then return security.Principal({ subject = "ada" }) end
  return nil
end

local function serving(options)
  local routes = kernel.routes("me", { filters = { security.BearerAuthentication(options) } })
  routes:get("/me", { name = "me", action = function(request)
    return { subject = request.principal and request.principal.subject or "anonymous" }
  end })
  local serve = kernel.Application({ routes = { routes } }):boot()
  return function(authorization)
    local fields = http.Fields()
    if type(authorization) == "table" then
      for _, value in ipairs(authorization) do fields:add("Authorization", value) end
    elseif authorization then
      fields:add("Authorization", authorization)
    end
    return serve(http.Request({ method = "GET", target = "/me", fields = fields }))
  end
end

function T:test_an_accepted_token_gives_the_action_its_principal()
  local response = serving({ verify = verify })("Bearer " .. SECRET)
  self:assert_equal(200, response.status)
  self:assert_match('"ada"', response.content)
end

function T:test_the_scheme_name_ignores_case()
  self:assert_equal(200, serving({ verify = verify })("bEARER " .. SECRET).status)
end

function T:test_no_credential_is_challenged_without_an_error_code()
  local response = serving({ verify = verify, realm = "api" })(nil)
  self:assert_equal(401, response.status)
  self:assert_equal('Bearer realm="api"', response.fields:get("WWW-Authenticate"))
end

function T:test_another_scheme_is_no_bearer_credential()
  local response = serving({ verify = verify })("Basic YTpi")
  self:assert_equal(401, response.status)
  self:assert_equal("Bearer", response.fields:get("WWW-Authenticate"))
end

function T:test_a_refused_token_is_invalid_token_and_never_echoed()
  local response = serving({ verify = verify, realm = "api" })("Bearer nope")
  self:assert_equal(401, response.status)
  self:assert_equal('Bearer realm="api", error="invalid_token"', response.fields:get("WWW-Authenticate"))
  self:assert_nil(response.content:find("nope", 1, true))
end

function T:test_a_malformed_credential_is_invalid_request()
  local serve = serving({ verify = verify })
  for _, value in ipairs({ "Bearer", "Bearer a b", "Bearer a,b", "Bearer =a", { "Bearer " .. SECRET, "Bearer x" } }) do
    local response = serve(value)
    self:assert_equal(400, response.status)
    self:assert_equal('Bearer error="invalid_request"', response.fields:get("WWW-Authenticate"))
  end
end

function T:test_optional_authentication_lets_an_anonymous_request_pass_and_still_refuses_a_bad_token()
  local serve = serving({ verify = verify, optional = true })
  self:assert_match('"anonymous"', serve(nil).content)
  self:assert_match('"ada"', serve("Bearer " .. SECRET).content)
  self:assert_equal(401, serve("Bearer nope").status)
end

function T:test_a_doubtful_answer_of_the_verifier_never_lets_the_request_pass()
  for _, answer in ipairs({ true, false, "ada", { subject = "ada" } }) do
    local response = serving({ verify = function() return answer end })("Bearer " .. SECRET)
    self:assert_equal(500, response.status)
    self:assert_nil(response.content:find(SECRET, 1, true))
  end
  self:assert_equal(500, serving({ verify = function() error("boom") end })("Bearer " .. SECRET).status)
end

function T:test_invalid_options_are_refused()
  for _, options in ipairs({
    {}, { verify = 1 }, { verify = verify, realm = 'a"b' }, { verify = verify, realm = "a\r\nb" },
    { verify = verify, optional = "yes" }, { verify = verify, unknown = true },
  }) do
    self:assert_error(function() security.BearerAuthentication(options) end, core.ArgumentError)
  end
end

return T
