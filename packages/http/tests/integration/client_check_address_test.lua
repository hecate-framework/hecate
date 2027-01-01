---@diagnostic disable: missing-fields, need-check-nil, param-type-mismatch, assign-type-mismatch  -- the tests pass invalid arguments on purpose
-- The `check_address` client option (OQ-74): every new connection is checked, redirects included; a pooled
-- connection is reused without a new call.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local QUIET <const> = require("hecate.log").Logger({ sinks = { require("hecate.log").MemorySink() }, severity = "debug" })
local T = test.Case("ClientCheckAddressTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local dir = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/"):gsub("/[^/]*$", "")
local support = dofile(dir .. "/../fixtures/client.lua")
local run = support.run
local Response, Client = http.Response, http.Client

local function base(port, path) return "http://127.0.0.1:" .. port .. (path or "/") end

local function start(action)
  local server = http.Server(action, { port = 0, logger = QUIET })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  return listener:local_address().port, function()
    server:shutdown(2)
    serving:value()
  end
end

function T:test_a_refused_address_fails_the_request_and_nothing_is_sent()
  run(self, function()
    local hits = 0
    local port, stop = start(function() hits = hits + 1; return Response(200, { content = "x" }) end)
    local client <close> = Client({ check_address = function(ip) return ip ~= "127.0.0.1" end })
    local err = self:assert_error(function() client:get(base(port)):read_content() end)
    self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
    self:assert_true(tostring(err):find("refused by check_address", 1, true) ~= nil, tostring(err))
    self:assert_equal(0, hits)
    client:close()
    stop()
  end)
end

function T:test_an_accepted_address_is_used()
  run(self, function()
    local port, stop = start(function() return Response(200, { content = "ok" }) end)
    local client <close> = Client({ check_address = function() return true end })
    self:assert_equal("ok", client:get(base(port)):read_content())
    client:close()
    stop()
  end)
end

function T:test_a_redirect_to_a_refused_address_is_checked_again()
  run(self, function()
    local reached = 0
    local target, stop_target = start(function() reached = reached + 1; return Response(200, { content = "t" }) end)
    local origin, stop_origin = start(function()
      return Response(302, { fields = http.Fields({ { "Location", base(target, "/t") } }) })
    end)
    local calls = 0
    -- The first connection (the origin) is accepted; the connection the redirect opens is refused.
    local client <close> = Client({ check_address = function() calls = calls + 1; return calls == 1 end })
    local err = self:assert_error(function() client:get(base(origin)):read_content() end)
    self:assert_true(tostring(err):find("refused by check_address", 1, true) ~= nil, tostring(err))
    self:assert_equal(0, reached)
    self:assert_equal(2, calls)
    client:close()
    stop_target(); stop_origin()
  end)
end

function T:test_a_pooled_connection_is_reused_without_a_new_call()
  run(self, function()
    local port, stop = start(function() return Response(200, { content = "ok" }) end)
    local calls = 0
    local client <close> = Client({ check_address = function() calls = calls + 1; return true end })
    client:get(base(port)):read_content()
    client:get(base(port)):read_content()
    self:assert_equal(1, calls)
    client:close()
    stop()
  end)
end

function T:test_an_https_connection_is_checked_too()
  if not require("hecate.net").tls.available() then return end
  run(self, function()
    local client <close> = Client({ check_address = function() return false end })
    local err = self:assert_error(function() client:get("https://127.0.0.1:1/") end)
    self:assert_equal("check_address", err.context.reason)
  end)
end

function T:test_the_option_must_be_a_function()
  local err = self:assert_error(function() Client({ check_address = true }) end)
  self:assert_true(tostring(err):find("invalid check_address", 1, true) ~= nil, tostring(err))
end

return T
