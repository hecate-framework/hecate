-- The messages of the connection phase and the generic response packets.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local messages = require("hecate.mysql.messages")
local errors = require("hecate.mysql.errors")
local support = require("hecate.mysql.testing")
local T = test.Case("MysqlMessagesTest")
local C = messages.CAPABILITY

function T:test_a_mysql_handshake_is_decoded()
  local h = messages.parse_handshake(support.handshake())
  self:assert_equal("8.0.36", h.server_version)
  self:assert_false(h.is_mariadb)
  self:assert_equal(77, h.connection_id)
  self:assert_equal(support.NONCE, h.nonce)
  self:assert_equal("caching_sha2_password", h.plugin)
  self:assert_true(h.capabilities & C.SSL ~= 0)
  self:assert_equal(255, h.charset)
end

function T:test_a_mariadb_handshake_loses_the_replication_prefix()
  local h = messages.parse_handshake(support.handshake({ version = "5.5.5-10.11.6-MariaDB-1:10.11.6+maria~ubu2204", plugin = "mysql_native_password" }))
  self:assert_equal("10.11.6-MariaDB-1:10.11.6+maria~ubu2204", h.server_version)
  self:assert_true(h.is_mariadb)
  self:assert_equal("mysql_native_password", h.plugin)
end

function T:test_an_older_server_may_omit_the_plugin_terminator()
  local payload = support.handshake({ plugin = false }) .. "caching_sha2_password"
  self:assert_equal("caching_sha2_password", messages.parse_handshake(payload).plugin)
end

function T:test_unsupported_servers_and_malformed_handshakes_are_refused()
  local old = "\9" .. support.handshake():sub(2)
  local ok, err = pcall(messages.parse_handshake, old)
  self:assert_false(ok)
  self:assert_equal("unsupported_server", err.context.reason)
  ok, err = pcall(messages.parse_handshake, support.handshake({ capabilities = 0 }))
  self:assert_false(ok)
  self:assert_equal("unsupported_server", err.context.reason)
  ok, err = pcall(messages.parse_handshake, support.handshake():sub(1, 30))
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, errors.ProtocolViolationError))
end

function T:test_the_ssl_request_is_the_32_byte_head_of_the_response()
  local caps = messages.BASE_CAPABILITIES | C.SSL
  local request = messages.ssl_request(caps, 45)
  self:assert_equal(32, #request)
  local response = messages.handshake_response({ capabilities = caps, charset = 45, user = "bob", auth_response = "XY",
    plugin = "caching_sha2_password" })
  self:assert_equal(request, response:sub(1, 32))
  self:assert_equal("bob\0\2XYcaching_sha2_password\0", response:sub(33))
  local capabilities, max, charset = string.unpack("<I4I4B", request)
  self:assert_equal(caps, capabilities)
  self:assert_equal(0x1000000, max)
  self:assert_equal(45, charset)
end

function T:test_the_response_names_the_database_when_the_capability_is_set()
  local with = messages.handshake_response({ capabilities = messages.BASE_CAPABILITIES | C.CONNECT_WITH_DB, charset = 45,
    user = "u", auth_response = "", database = "app", plugin = "caching_sha2_password" })
  self:assert_equal("u\0\0app\0caching_sha2_password\0", with:sub(33))
end

function T:test_packets_are_classified()
  self:assert_equal("ok", messages.kind(support.ok()))
  self:assert_equal("err", messages.kind(support.err(1045, "28000", "x")))
  self:assert_equal("eof", messages.kind("\254\0\0\2\0"))
  self:assert_equal("auth_switch", messages.kind(support.auth_switch("caching_sha2_password", support.NONCE)))
  self:assert_equal("auth_more_data", messages.kind(support.more_data("\3")))
end

function T:test_ok_err_and_eof_are_decoded()
  local ok = messages.parse_ok("\0\5\200\2\0\3\0info")
  self:assert_equal(5, ok.affected_rows)
  self:assert_equal(200, ok.last_insert_id)
  self:assert_equal(2, ok.status)
  self:assert_equal(3, ok.warnings)
  self:assert_equal("info", ok.info)
  local err = messages.parse_err(support.err(1062, "23000", "Duplicate"))
  self:assert_equal(1062, err.code)
  self:assert_equal("23000", err.sqlstate)
  self:assert_equal("Duplicate", err.message)
  local bare = messages.parse_err(support.err(1040, nil, "Too many connections"))
  self:assert_nil(bare.sqlstate)
  self:assert_equal("Too many connections", bare.message)
  local eof = messages.parse_eof("\254\1\0\8\0")
  self:assert_equal(1, eof.warnings)
  self:assert_equal(8, eof.status)
  self:assert_false((pcall(messages.parse_eof, "\254" .. string.rep("x", 9))))
end

function T:test_an_auth_switch_request_drops_the_terminator_of_its_data()
  local plugin, data = messages.parse_auth_switch(support.auth_switch("caching_sha2_password", support.NONCE))
  self:assert_equal("caching_sha2_password", plugin)
  self:assert_equal(support.NONCE, data)
end

return T
