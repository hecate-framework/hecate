---@diagnostic disable: undefined-field, assign-type-mismatch, param-type-mismatch, return-type-mismatch  -- fake streams carry an `ip`; some tests pass invalid options on purpose
-- The `check_address(ip)` option of `net.connect` (OQ-74): called on each resolved address before a
-- connection to that very address; a refused address is dropped, none left is a `TransportError`.
-- Deterministic: scripted `reactor.resolve` and `reactor.connect_tcp`.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local T = test.Case("CheckAddressTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

--- Runs `fn(connected)` with `addresses` as the resolver's answer; `connected` lists the addresses connected to.
local function run(addresses, fn)
  local resolve, connect_tcp = reactor.resolve, reactor.connect_tcp
  local connected = {}
  reactor.resolve = function() return addresses end
  reactor.connect_tcp = function(ip)
    connected[#connected + 1] = ip
    local stream = { ip = ip }
    function stream:close() end
    return stream
  end
  local ok, result = pcall(function()
    return reactor.Reactor({ clock = "virtual" }):run(function() return fn(connected) end)
  end)
  reactor.resolve, reactor.connect_tcp = resolve, connect_tcp
  if not ok then error(result, 0) end
  return result
end

local PUBLIC = { ip = "93.184.216.34", family = "inet" }
local LOOPBACK = { ip = "127.0.0.1", family = "inet" }

local function deny_loopback(ip) return ip ~= "127.0.0.1" end

function T:test_an_accepted_address_is_connected()
  local seen = {}
  run({ PUBLIC }, function(connected)
    net.connect("example.org", 80, { check_address = function(ip) seen[#seen + 1] = ip; return true end })
    self:assert_equal("93.184.216.34", connected[1])
  end)
  self:assert_equal(1, #seen)
  self:assert_equal("93.184.216.34", seen[1])
end

function T:test_a_name_resolving_to_loopback_is_refused_and_never_connected()
  run({ LOOPBACK }, function(connected)
    local err = self:assert_error(function() net.connect("evil.example", 80, { check_address = deny_loopback }) end)
    self:assert_true(core.is_instance_of(err, reactor.TransportError), tostring(err))
    self:assert_true(tostring(err):find("refused by check_address", 1, true) ~= nil, tostring(err))
    self:assert_true(tostring(err):find("127.0.0.1", 1, true) == nil, "the refused address must not leak")
    self:assert_equal(1, err.context.refused)
    self:assert_equal("check_address", err.context.reason)
    self:assert_equal(0, #connected)
  end)
end

function T:test_a_literal_address_is_checked_too()
  run({ LOOPBACK }, function(connected)
    self:assert_error(function() net.connect("127.0.0.1", 80, { check_address = deny_loopback }) end)
    self:assert_equal(0, #connected)
  end)
end

function T:test_an_unsafe_address_is_dropped_when_a_safe_one_remains()
  run({ LOOPBACK, PUBLIC }, function(connected)
    net.connect("mixed.example", 80, { check_address = deny_loopback })
    self:assert_equal(1, #connected)
    self:assert_equal("93.184.216.34", connected[1])
  end)
end

function T:test_the_check_is_called_once_per_address_in_order()
  local seen = {}
  run({ LOOPBACK, PUBLIC }, function()
    net.connect("mixed.example", 80, { check_address = function(ip) seen[#seen + 1] = ip; return ip ~= "127.0.0.1" end })
  end)
  self:assert_equal(2, #seen)
  self:assert_equal("127.0.0.1", seen[1])
  self:assert_equal("93.184.216.34", seen[2])
end

function T:test_only_true_allows()
  run({ PUBLIC }, function(connected)
    self:assert_error(function() net.connect("example.org", 80, { check_address = function() return "yes" end }) end)
    self:assert_equal(0, #connected)
  end)
end

function T:test_the_option_must_be_a_function()
  local err = self:assert_error(function() net.connect("example.org", 80, { check_address = "no" }) end)
  self:assert_true(tostring(err):find("net.connect: option check_address must be a function", 1, true) ~= nil, tostring(err))
end

function T:test_listen_has_no_such_option()
  local err = self:assert_error(function() net.listen("127.0.0.1", 0, { check_address = deny_loopback }) end)
  self:assert_true(tostring(err):find("unknown option check_address", 1, true) ~= nil, tostring(err))
end

function T:test_connect_tls_validates_the_option()
  local err = self:assert_error(function() net.connect_tls("example.org", 443, { check_address = 1 }) end)
  self:assert_true(tostring(err):find("check_address must be a function", 1, true) ~= nil, tostring(err))
end

function T:test_connect_tls_refuses_before_any_connection()
  if not net.tls.available() then return end
  run({ LOOPBACK }, function(connected)
    local err = self:assert_error(function() net.connect_tls("evil.example", 443, { check_address = deny_loopback }) end)
    self:assert_equal("check_address", err.context.reason)
    self:assert_equal(0, #connected)
  end)
end

return T
