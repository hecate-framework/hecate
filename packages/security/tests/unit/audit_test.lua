---@diagnostic disable: param-type-mismatch, assign-type-mismatch, missing-fields, undefined-field
-- What is logged of authentications and authorisations (OWASP ASVS V16), and that no credential is.
local test = require("hecate.test")
local http = require("hecate.http")
local kernel = require("hecate.kernel")
local log = require("hecate.log")
local security = require("hecate.security")
local T = test.Case("SecurityAuditTest")

local TOKEN = "s3cr3t-token.value"

-- Serves one request with the default logger kept in memory; gives the records of this package and their text.
local function logged(request)
  local sessions = security.Sessions({ store = security.MemorySessionStore() })
  local bearer = security.BearerAuthentication({ verify = function(token)
    if token == TOKEN then return security.Principal({ subject = "ada", scopes = { "read" } }) end
    return nil
  end })
  local api = kernel.routes("api", { filters = { bearer,
    security.Authorisation({ policy = function(_, asked) return asked.method == "GET" end }) } })
  api:get("/orders", { name = "orders", action = function() return {} end })
  api:post("/orders", { name = "order", action = function() return {} end })
  local scoped = kernel.routes("scoped", { filters = { bearer, security.Authorisation({ scopes = { "write" } }) } })
  scoped:get("/admin", { name = "admin", action = function() return {} end })
  local web = kernel.routes("web", { filters = { security.SessionAuthentication({ sessions = sessions }) } })
  web:post("/notes", { name = "notes", action = function() return {} end })
  web:post("/login", { name = "login", action = function() return {} end })
  local open = kernel.routes("open", {})
  open:post("/start", { name = "start", action = function(asked)
    sessions:start(asked, security.Principal({ subject = "ada" }))
  end })
  local serve = kernel.Application({ routes = { api, scoped, web, open } }):boot()
  local sink = log.MemorySink()
  log.set_default(log.Logger({ severity = "debug", sinks = { sink } }))
  local fields = http.Fields()
  for name, value in pairs(request.fields or {}) do fields:add(name, value) end
  local ran, failure = pcall(serve, http.Request({ method = request.method or "GET", target = request.target, fields = fields }))
  log.set_default(nil)
  assert(ran, failure)
  local records = {}
  for _, record in ipairs(sink:records()) do
    if record.fields.code and record.fields.code:match("^hecate%.security%.") then records[#records + 1] = record end
  end
  return records
end

function T:one(request, severity, code, reason)
  local records = logged(request)
  self:assert_equal(1, #records)
  local record = records[1]
  self:assert_equal(severity, record.severity.name)
  self:assert_equal("hecate.security." .. code, record.fields.code)
  self:assert_equal(reason, record.fields.reason)
  for _, value in pairs(record.fields) do self:assert_nil(tostring(value):find(TOKEN, 1, true)) end
  return record
end

function T:test_a_refused_credential_is_logged_without_it()
  local record = self:one({ target = "/orders", fields = { Authorization = "Bearer " .. TOKEN .. "x" } },
    "warning", "authentication_refused", "invalid_token")
  self:assert_equal("GET", record.fields.method)
  self:assert_equal("/orders", record.fields.path)
  self:one({ target = "/orders", fields = { Authorization = "Bearer " .. TOKEN .. " x" } },
    "warning", "authentication_refused", "invalid_request")
end

function T:test_a_request_without_credential_is_not_logged()
  self:assert_equal(0, #logged({ target = "/orders" }))
  self:assert_equal(0, #logged({ method = "POST", target = "/notes" }))
end

function T:test_a_refused_authorisation_names_the_subject()
  local bearer = { Authorization = "Bearer " .. TOKEN }
  local record = self:one({ method = "POST", target = "/orders", fields = bearer }, "warning", "authorisation_refused", "policy")
  self:assert_equal("ada", record.fields.subject)
  self:one({ target = "/admin", fields = bearer }, "warning", "authorisation_refused", "insufficient_scope")
  self:assert_equal(0, #logged({ target = "/orders", fields = bearer }))
end

function T:test_a_session_that_is_not_live_and_a_request_of_another_origin_are_logged()
  self:one({ method = "POST", target = "/notes", fields = { Cookie = "__Host-session=" .. ("A"):rep(43) } },
    "informational", "authentication_refused", "no_session")
  self:one({ method = "POST", target = "/login", fields = { Origin = "https://evil.example" } },
    "warning", "request_refused", "cross_origin")
end

function T:test_a_refused_json_web_token_logs_why_and_nothing_of_it()
  local sink = log.MemorySink()
  log.set_default(log.Logger({ sinks = { sink } }))
  local verifier = security.JwtVerifier({ algorithm = "HS256", key = ("k"):rep(32), issuer = "i", audience = "a" })
  self:assert_nil(verifier:verify(TOKEN))
  log.set_default(nil)
  local record = sink:records()[1]
  self:assert_equal("informational", record.severity.name)
  self:assert_equal("hecate.security.token_refused", record.fields.code)
  self:assert_equal("malformed", record.fields.reason)
  for _, value in pairs(record.fields) do self:assert_nil(tostring(value):find(TOKEN, 1, true)) end
end

function T:test_the_start_of_a_session_is_logged()
  local record = self:one({ method = "POST", target = "/start" }, "informational", "session_started", nil)
  self:assert_equal("ada", record.fields.subject)
end

return T
