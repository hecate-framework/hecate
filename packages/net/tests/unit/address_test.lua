---@diagnostic disable: param-type-mismatch
-- `net.is_internal_address`: the IANA IPv4 and IPv6 special-purpose address registries (OQ-206).
local test = require("hecate.test")
local core = require("hecate.core")
local net = require("hecate.net")
local T = test.Case("InternalAddressTest")

function T:test_special_purpose_ipv4_addresses_are_internal()
  for _, ip in ipairs({
    "0.0.0.0", "10.0.0.1", "100.64.0.1", "100.127.255.255", "127.0.0.1", "127.255.255.254", "169.254.169.254",
    "172.16.0.1", "172.31.255.255", "192.0.0.8", "192.0.2.1", "192.88.99.1", "192.168.1.1", "198.18.0.1",
    "198.19.255.255", "168.63.129.16", "198.51.100.7", "203.0.113.9", "224.0.0.1", "239.255.255.255", "240.0.0.1", "255.255.255.255",
  }) do
    self:assert_true(net.is_internal_address(ip), ip)
  end
end

function T:test_the_neighbours_of_those_blocks_are_public()
  for _, ip in ipairs({
    "1.1.1.1", "8.8.8.8", "9.255.255.255", "11.0.0.0", "100.63.255.255", "100.128.0.0", "126.255.255.255", "128.0.0.1",
    "169.253.255.255", "169.255.0.0", "172.15.255.255", "172.32.0.0", "192.0.1.1", "192.167.255.255", "192.169.0.0",
    "198.17.255.255", "198.20.0.0", "223.255.255.255",
  }) do
    self:assert_false(net.is_internal_address(ip), ip)
  end
end

function T:test_only_global_unicast_ipv6_is_public()
  for _, ip in ipairs({
    "::", "::1", "fe80::1", "fe80::1%eth0", "fc00::1", "fd12:3456::1", "ff02::1", "fec0::1", "100::1", "::ffff:8.8.8.8",
    "::8.8.8.8", "64:ff9b:1::1", "2001::1", "2001:1ff:ffff::1", "2001:db8::1", "3fff::1", "3fff:fff::1", "4000::1",
    "5f00::1",
  }) do
    self:assert_true(net.is_internal_address(ip), ip)
  end
  for _, ip in ipairs({
    "2001:200::1", "2001:4860:4860::8888", "2606:4700:4700::1111", "2A00:1450:4007::200E", "3fff:1000::1",
    "2003:0db8:0000:0000:0000:0000:0000:0001", "2600::",
  }) do
    self:assert_false(net.is_internal_address(ip), ip)
  end
end

function T:test_a_translated_address_is_judged_by_the_ipv4_address_it_carries()
  self:assert_true(net.is_internal_address("64:ff9b::7f00:1"))
  self:assert_true(net.is_internal_address("64:ff9b::10.0.0.1"))
  self:assert_false(net.is_internal_address("64:ff9b::808:808"))
  self:assert_true(net.is_internal_address("2002:c0a8:101::1"))
  self:assert_false(net.is_internal_address("2002:808:808::1"))
end

function T:test_a_text_that_is_not_an_address_is_internal()
  for _, ip in ipairs({
    "", "localhost", "8.8.8", "8.8.8.8.8", "256.1.1.1", "010.0.0.1", "0x7f.0.0.1", "2130706433", " 8.8.8.8", "8.8.8.8\n",
    ":::", "2600::1::2", "2600:1:2:3:4:5:6", "2600:1:2:3:4:5:6:7:8", "2600::12345", "2600::g", "2600:1:2:3:4:5:6:7::",
    ":2600::1", "2600::1:", "2600::8.8.8", "8.8.8.8::",
  }) do
    self:assert_true(net.is_internal_address(ip), ("%q"):format(ip))
  end
end

function T:test_a_value_that_is_not_a_string_is_refused()
  self:assert_error(function() net.is_internal_address(nil) end, core.ArgumentError)
  self:assert_error(function() net.is_internal_address(1) end, core.ArgumentError)
end

return T
