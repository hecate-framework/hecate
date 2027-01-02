---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields, undefined-field
local test = require("hecate.test")
local core = require("hecate.core")
local http = require("hecate.http")
local kernel = require("hecate.kernel")
local security = require("hecate.security")
local T = test.Case("AuthorisationTest")

--- Serves `GET /orders/{owner}` behind bearer authentication (the token is the subject, `+w` adds `orders.write`)
--- and the authorisation of `options`.
local function serving(options)
  local authentication = security.BearerAuthentication({
    optional = true,
    verify = function(token)
      local subject, writes = token:match("^(%a+)(%+?)")
      return security.Principal({ subject = subject, scopes = writes == "+" and { "orders.read", "orders.write" } or { "orders.read" } })
    end,
  })
  local routes = kernel.routes("orders", { filters = { authentication, security.Authorisation(options) } })
  routes:get("/orders/{owner}", { name = "orders.list",
    parameters = { path = { owner = require("hecate.schema").string() } },
    action = function() return { ok = true } end })
  local serve = kernel.Application({ routes = { routes } }):boot()
  return function(token, owner)
    local fields = http.Fields()
    if token then fields:add("Authorization", "Bearer " .. token) end
    return serve(http.Request({ method = "GET", target = "/orders/" .. (owner or "ada"), fields = fields }))
  end
end

function T:test_a_request_without_a_principal_is_challenged()
  local response = serving({ scopes = { "orders.read" } })(nil)
  self:assert_equal(401, response.status)
  self:assert_equal("Bearer", response.fields:get("WWW-Authenticate"))
end

function T:test_missing_scopes_answer_insufficient_scope()
  local serve = serving({ scopes = { "orders.read", "orders.write" }, realm = "api" })
  local response = serve("ada")
  self:assert_equal(403, response.status)
  self:assert_equal('Bearer realm="api", error="insufficient_scope", scope="orders.read orders.write"',
    response.fields:get("WWW-Authenticate"))
  self:assert_equal(200, serve("ada+").status)
end

function T:test_a_policy_reads_the_principal_and_the_request()
  local serve = serving({ policy = function(principal, request) return request.segments[2] == principal.subject end })
  self:assert_equal(200, serve("ada", "ada").status)
  local refused = serve("ada", "bob")
  self:assert_equal(403, refused.status)
  self:assert_nil(refused.fields:get("WWW-Authenticate"))
end

function T:test_only_true_grants()
  for _, answer in ipairs({ false, "yes", 1, {} }) do
    self:assert_equal(403, serving({ policy = function() return answer end })("ada").status)
  end
  self:assert_equal(403, serving({ policy = function() return nil end })("ada").status)
  self:assert_equal(500, serving({ policy = function() error("boom") end })("ada").status)
end

function T:test_a_value_that_is_not_a_principal_is_no_principal()
  local filter = security.Authorisation({ policy = function() return true end })
  local called = false
  self:assert_error(function()
    filter:handle({ principal = { subject = "ada" } }, function() called = true end)
  end, kernel.problem.Unauthorized)
  self:assert_false(called)
end

-- A misspelled constant in the list is a nil: a list with a hole must never require fewer scopes than written.
function T:test_a_scope_list_with_a_hole_or_another_key_is_refused()
  local missing = nil
  for _, scopes in ipairs({
    { missing, "a" }, { "a", missing, "b" }, { missing, missing, "c" }, { "a", also = "b" }, { "a", [3] = "b" },
  }) do
    self:assert_error(function() security.Authorisation({ scopes = scopes }) end, core.ArgumentError)
  end
end

function T:test_invalid_options_are_refused()
  for _, options in ipairs({
    {}, { scopes = {} }, { scopes = "a" }, { scopes = { "a b" } }, { scopes = { 'a"' } }, { policy = true },
    { scopes = { "a" }, unknown = 1 },
  }) do
    self:assert_error(function() security.Authorisation(options) end, core.ArgumentError)
  end
end

return T
