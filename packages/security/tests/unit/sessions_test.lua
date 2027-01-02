---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields
-- Server-side sessions behind a cookie (ADR 0039), through the application that serves the requests.
local test = require("hecate.test")
local core = require("hecate.core")
local http = require("hecate.http")
local kernel = require("hecate.kernel")
local security = require("hecate.security")
local T = test.Case("SessionsTest")

local NOW = 1800000000

-- An application with a login, a logout and a protected resource, and a clock the test moves.
local function application(options)
  options = options or {}
  local time = { now = NOW }
  local function clock() return time.now end
  local store = options.store or security.MemorySessionStore({ clock = clock })
  local sessions = security.Sessions({
    store = store, clock = clock, idle_timeout = options.idle_timeout, lifetime = options.lifetime,
    trusted_origins = { "https://app.example" },
  })
  local optional = security.SessionAuthentication({ sessions = sessions, optional = true })
  local required = security.SessionAuthentication({ sessions = sessions })
  local public = kernel.routes("public", { filters = { optional } })
  public:post("/login", { name = "login", action = function(request)
    local response = http.Response(204)
    response:set_cookie(sessions:start(request, security.Principal({
      subject = "ada", scopes = { "orders.read" }, claims = { name = "Ada" },
    })))
    return response
  end })
  public:post("/logout", { name = "logout", action = function(request)
    local response = http.Response(204)
    response:set_cookie(sessions:finish(request))
    return response
  end })
  local private = kernel.routes("private", { filters = { required } })
  private:get("/me", { name = "me", action = function(request)
    return { subject = request.principal.subject, name = request.principal.claims.name }
  end })
  local guarded = kernel.routes("guarded", {
    filters = { required, security.Authorisation({ scopes = { "orders.write" } }) },
  })
  guarded:get("/orders", { name = "orders", action = function() return {} end })
  -- A login without the filter, and a route that changes what it was given.
  local bare = kernel.routes("bare", {})
  bare:post("/bare-login", { name = "bare_login", action = function(request)
    local principal = security.Principal({ subject = "ada", scopes = {}, claims = { roles = { "reader" } } })
    local response = http.Response(204)
    response:set_cookie(sessions:start(request, principal))
    principal.scopes[1], principal.claims.roles[2] = "orders.write", "admin"
    return response
  end })
  local roles = kernel.routes("roles", { filters = { required } })
  roles:get("/roles", { name = "roles", action = function(request)
    local seen = { scopes = #request.principal.scopes, roles = #request.principal.claims.roles }
    request.principal.scopes[1], request.principal.claims.roles[2] = "orders.write", "admin"
    return seen
  end })
  local serve = kernel.Application({ routes = { public, private, guarded, bare, roles } }):boot()
  local function call(method, target, cookie, extra)
    local fields = http.Fields()
    fields:add("Host", "api.example")
    if cookie then fields:add("Cookie", cookie) end
    for name, value in pairs(extra or {}) do fields:add(name, value) end
    return serve(http.Request({ method = method, target = target, fields = fields }))
  end
  return call, time, store
end

-- The `name=value` a client sends back, from the `Set-Cookie` line of a response.
local function cookie_of(response) return (response.fields:get_all("Set-Cookie")[1]:match("^[^;]*")) end

local function login(call, cookie) return cookie_of(call("POST", "/login", cookie)) end

function T:test_a_session_cookie_authenticates_the_requests_that_follow()
  local call = application()
  local response = call("GET", "/me", login(call))
  self:assert_equal(200, response.status)
  self:assert_match('"ada"', response.content)
  self:assert_match('"Ada"', response.content)
end

function T:test_the_cookie_is_bound_to_the_host_and_hidden_from_scripts()
  local call = application()
  local line = call("POST", "/login").fields:get_all("Set-Cookie")[1]
  self:assert_match("^__Host%-session=[A-Za-z0-9_-]+;", line)
  for _, attribute in ipairs({ "; Path=/", "; Secure", "; HttpOnly", "; SameSite=Lax" }) do
    self:assert_true(line:find(attribute, 1, true) ~= nil)
  end
  self:assert_nil(line:find("Domain", 1, true))
end

function T:test_the_store_never_sees_the_token()
  local written = {}
  local call = application({ store = {
    get = function() return nil end,
    put = function(_, id, record) written[id] = record end,
    touch = function() end,
    delete = function() end,
  } })
  local token = assert(login(call):match("=(.*)$"))
  local id = assert(next(written))
  self:assert_equal(64, #id)
  self:assert_nil(id:find(token, 1, true))
end

function T:test_without_a_live_session_the_request_is_challenged()
  local call = application()
  for _, cookie in ipairs({ false, "__Host-session=unknown", "__Host-session=" .. ("A"):rep(43), "other=1" }) do
    local response = call("GET", "/me", cookie or nil)
    self:assert_equal(401, response.status)
    self:assert_equal("Cookie", response.fields:get("WWW-Authenticate"))
  end
end

function T:test_a_login_replaces_the_session_the_request_came_with()
  local call = application()
  local first = login(call)
  local second = login(call, first)
  self:assert_true(first ~= second)
  self:assert_equal(401, call("GET", "/me", first).status)
  self:assert_equal(200, call("GET", "/me", second).status)
end

function T:test_a_logout_ends_the_session_and_removes_the_cookie()
  local call = application()
  local cookie = login(call)
  local line = call("POST", "/logout", cookie).fields:get_all("Set-Cookie")[1]
  self:assert_match("^__Host%-session=;", line)
  self:assert_true(line:find("; Max-Age=0", 1, true) ~= nil)
  self:assert_equal(401, call("GET", "/me", cookie).status)
end

function T:test_an_idle_session_expires_and_a_used_one_goes_on()
  local call, time = application({ idle_timeout = 100, lifetime = 1000 })
  local cookie = login(call)
  for _ = 1, 4 do
    time.now = time.now + 90
    self:assert_equal(200, call("GET", "/me", cookie).status)
  end
  time.now = time.now + 100
  self:assert_equal(401, call("GET", "/me", cookie).status)
end

function T:test_a_session_ends_after_its_lifetime_however_used()
  local call, time = application({ idle_timeout = 100, lifetime = 150 })
  local cookie = login(call)
  time.now = NOW + 90
  self:assert_equal(200, call("GET", "/me", cookie).status)
  time.now = NOW + 150
  self:assert_equal(401, call("GET", "/me", cookie).status)
end

function T:test_an_unsafe_request_from_another_origin_is_refused()
  local call = application()
  local cookie = login(call)
  for _, fields in ipairs({
    { ["Sec-Fetch-Site"] = "cross-site" }, { ["Sec-Fetch-Site"] = "same-site" },
    { Origin = "https://evil.example" }, { Origin = "null" }, { Origin = "https://api.example.evil" },
  }) do
    self:assert_equal(403, call("POST", "/logout", cookie, fields).status)
  end
  self:assert_equal(200, call("GET", "/me", cookie).status)
end

function T:test_the_own_origin_the_trusted_ones_and_clients_other_than_browsers_pass()
  local call = application()
  for _, fields in ipairs({
    {}, { ["Sec-Fetch-Site"] = "same-origin" }, { ["Sec-Fetch-Site"] = "none" }, { Origin = "https://API.example" },
    { Origin = "https://app.example", ["Sec-Fetch-Site"] = "same-site" },
  }) do
    self:assert_equal(204, call("POST", "/login", nil, fields).status)
  end
  self:assert_equal(200, call("GET", "/me", login(call), { ["Sec-Fetch-Site"] = "cross-site" }).status)
end

function T:test_a_missing_scope_of_a_session_is_forbidden_without_a_bearer_challenge()
  local call = application()
  local response = call("GET", "/orders", login(call))
  self:assert_equal(403, response.status)
  self:assert_nil(response.fields:get("WWW-Authenticate"))
end

function T:test_an_anonymous_request_of_a_session_application_is_not_challenged_for_a_bearer_token()
  local sessions = security.Sessions({ store = security.MemorySessionStore() })
  local filter = security.SessionAuthentication({ sessions = sessions, optional = true })
  self:assert_equal("__Host-session", filter:security_scheme().name)
  local routes = kernel.routes("any", { filters = { filter, security.Authorisation({ scopes = { "read" } }) } })
  routes:get("/any", { name = "any", action = function() return {} end })
  local serve = kernel.Application({ routes = { routes } }):boot()
  local response = serve(http.Request({ method = "GET", target = "/any" }))
  self:assert_equal(401, response.status)
  self:assert_equal("Cookie", response.fields:get("WWW-Authenticate"))
end

function T:test_a_change_to_a_principal_does_not_reach_the_session()
  local call = application()
  local cookie = cookie_of(call("POST", "/bare-login"))
  for _ = 1, 2 do
    local content = call("GET", "/roles", cookie).content
    self:assert_match('"scopes":0', content)
    self:assert_match('"roles":1', content)
  end
end

function T:test_a_login_or_logout_of_another_origin_is_refused_without_the_filter()
  local call = application()
  self:assert_equal(403, call("POST", "/bare-login", nil, { ["Sec-Fetch-Site"] = "cross-site" }).status)
  self:assert_equal(403, call("POST", "/bare-login", nil, { Origin = "http://api.example" }).status)
  self:assert_equal(204, call("POST", "/bare-login", nil, { Origin = "https://api.example" }).status)
end

function T:test_one_subject_holds_a_bounded_number_of_sessions()
  local store = security.MemorySessionStore({ max_sessions_per_subject = 2, clock = function() return NOW end })
  store:put("other", { subject = "bob", seen_at = NOW - 50, expires_at = NOW + 100 })
  for index, id in ipairs({ "a", "b", "c" }) do
    store:put(id, { subject = "ada", seen_at = NOW + index, expires_at = NOW + 100 })
  end
  self:assert_nil(store:get("a"))
  self:assert_not_nil(store:get("b"))
  self:assert_not_nil(store:get("c"))
  self:assert_not_nil(store:get("other"))
end

function T:test_the_memory_store_drops_the_least_recently_used_session_when_full()
  local store = security.MemorySessionStore({ max_sessions = 2, clock = function() return NOW end })
  store:put("a", { subject = "a", seen_at = NOW - 10, expires_at = NOW + 30 })
  store:put("b", { subject = "b", seen_at = NOW, expires_at = NOW + 10 })
  store:put("c", { subject = "c", seen_at = NOW, expires_at = NOW + 30 })
  self:assert_nil(store:get("a"))
  self:assert_not_nil(store:get("b"))
  self:assert_not_nil(store:get("c"))
end

function T:test_the_memory_store_does_not_bring_back_a_deleted_session()
  local store = security.MemorySessionStore()
  store:touch("gone", NOW)
  self:assert_nil(store:get("gone"))
end

function T:test_invalid_options_are_refused()
  local store = security.MemorySessionStore()
  for _, options in ipairs({
    {}, { store = {} }, { store = store, idle_timeout = 0 }, { store = store, lifetime = -1 },
    { store = store, cookie_name = "a b" }, { store = store, same_site = "None" }, { store = store, secure = false },
  }) do
    self:assert_error(function() security.Sessions(options) end, core.ArgumentError)
  end
  local sessions = security.Sessions({ store = store })
  for _, options in ipairs({
    {}, { sessions = {} }, { sessions = sessions, optional = 1 }, { sessions = sessions, trusted_origins = {} },
  }) do
    self:assert_error(function() security.SessionAuthentication(options) end, core.ArgumentError)
  end
  for _, origin in ipairs({ "null", "app.example", "https://app.example/path" }) do
    self:assert_error(function() security.Sessions({ store = store, trusted_origins = { origin } }) end,
      core.ArgumentError)
  end
  self:assert_error(function() security.MemorySessionStore({ max_sessions = 0 }) end, core.ArgumentError)
  self:assert_error(function() security.MemorySessionStore({ max_sessions_per_subject = 0 }) end, core.ArgumentError)
end

return T
