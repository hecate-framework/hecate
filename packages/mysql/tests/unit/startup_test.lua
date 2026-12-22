-- Transport security and login, with the server played on a scripted in-memory stream.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local Connection = require("hecate.mysql.connection")
local messages = require("hecate.mysql.messages")
local errors = require("hecate.mysql.errors")
local auth = require("hecate.mysql.auth")
local crypto = require("hecate.mysql.crypto")
local ScriptedStream = require("hecate.mysql.scripted")
local support = require("hecate.mysql.testing")
local T = test.Case("MysqlStartupTest")
local C = messages.CAPABILITY

function T:set_up() support.fake_sha256() end
function T:tear_down() crypto.set_provider(nil) end

local function options(extra)
  local o = { user = "bob", password = "pencil", database = "app", host = "db.example" }
  for k, v in pairs(extra or {}) do o[k] = v end
  return o
end

-- A server that answers the client's packets in order with the given payloads (sequence ids continue from the client's).
local function server(handshake, answers, extra)
  local index = 0
  local o = { replies = { support.framed(handshake, 0) }, chunk_size = extra and extra.chunk_size }
  o.responder = function(written)
    local packets = support.packets(written)
    index = index + 1
    local answer = answers[index]
    if not answer then return nil end
    local sequence, out = (packets[#packets].sequence + 1) & 0xff, {}
    for _, payload in ipairs(type(answer) == "table" and answer or { answer }) do
      out[#out + 1] = support.framed(payload, sequence)
      sequence = (sequence + 1) & 0xff
    end
    return table.concat(out)
  end
  return ScriptedStream(o)
end

function T:test_the_scramble_is_the_sha256_xor_of_the_caching_sha2_password_scheme()
  local nonce = support.NONCE
  local s1 = crypto.sha256("pencil")
  local mask = crypto.sha256(crypto.sha256(s1) .. nonce)
  local expected = {}
  for i = 1, 32 do expected[i] = string.char(s1:byte(i) ~ mask:byte(i)) end
  self:assert_equal(table.concat(expected), auth.scramble("pencil", nonce))
  self:assert_equal("", auth.scramble("", nonce))
end

function T:test_the_scramble_matches_a_reference_vector()
  crypto.set_provider(nil)
  if not crypto.available() then
    print("SKIP: luasodium is not installed")
    return
  end
  local nonce = "\1\2\3\4\5\6\7\8\9\10\11\12\13\14\15\16\17\18\19\20"
  self:assert_equal("746ebe205d56a0707acb3e796e834e0dd7b1d61743b26bd5202c7a623230c7c9", crypto.hex(auth.scramble("secret", nonce)))
  self:assert_equal("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", crypto.hex(crypto.sha256("abc")))
end

function T:test_the_fast_authentication_path_logs_in()
  local stream = server(support.handshake({ version = "8.0.36" }), { { support.more_data(auth.FAST_AUTH_SUCCESS), support.ok(2) } }, { chunk_size = 5 })
  local connection = Connection.establish(stream, options())
  self:assert_equal("8.0.36", connection:server_version())
  self:assert_false(connection:is_mariadb())
  self:assert_equal(77, connection:connection_id())
  self:assert_false(connection:is_secure())
  self:assert_equal(2, connection:status())
  local sent = support.packets(stream:written())
  self:assert_equal(1, #sent)
  self:assert_equal(1, sent[1].sequence)
  local payload = sent[1].payload
  self:assert_equal(messages.CHARSET_UTF8MB4, payload:byte(9))
  self:assert_match("bob%z", payload)
  self:assert_match("app%z", payload)
  self:assert_match("caching_sha2_password%z$", payload)
  self:assert_true(payload:find(auth.scramble("pencil", support.NONCE), 1, true) ~= nil)
  self:assert_nil(payload:find("pencil", 1, true))
  local caps = string.unpack("<I4", payload)
  self:assert_true(caps & C.PROTOCOL_41 ~= 0 and caps & C.PLUGIN_AUTH ~= 0 and caps & C.CONNECT_WITH_DB ~= 0)
  self:assert_equal(0, caps & C.SSL)
  connection:close()
  self:assert_true(stream.closed)
end

function T:test_an_empty_password_sends_an_empty_response()
  local stream = server(support.handshake(), { support.ok() })
  Connection.establish(stream, options({ password = false, database = false })):close()
  local payload = support.packets(stream:written())[1].payload
  self:assert_match("bob%z%zcaching_sha2_password%z$", payload)
end

function T:test_an_auth_switch_to_caching_sha2_password_uses_the_new_nonce()
  local fresh = "ABCDEFGHIJKLMNOPQRST"
  local stream = server(support.handshake({ plugin = "mysql_native_password" }),
    { support.auth_switch("caching_sha2_password", fresh), support.ok() })
  Connection.establish(stream, options()):close()
  local sent = support.packets(stream:written())
  self:assert_equal(2, #sent)
  self:assert_equal(3, sent[2].sequence)
  self:assert_equal(auth.scramble("pencil", fresh), sent[2].payload)
end

function T:test_a_server_that_keeps_switching_authentication_is_cut_off()
  local answers = {}
  for i = 1, 40 do answers[i] = support.auth_switch("caching_sha2_password", support.NONCE) end
  local stream = server(support.handshake(), answers)
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("unexpected_packet", err.context.reason)
  self:assert_true(stream.closed)
end

function T:test_mysql_native_password_is_refused_with_a_clear_error()
  local stream = server(support.handshake({ plugin = "mysql_native_password" }),
    { support.auth_switch("mysql_native_password", support.NONCE) })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, errors.AuthenticationError))
  self:assert_equal("unsupported_method", err.context.reason)
  self:assert_equal("mysql_native_password", err.context.method)
  self:assert_match("OQ%-45", err.message)
  self:assert_nil(err.message:find("pencil", 1, true))
  self:assert_true(stream.closed)
end

function T:test_the_full_authentication_without_tls_is_refused()
  local stream = server(support.handshake(), { support.more_data(auth.PERFORM_FULL_AUTH) })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("rsa_unsupported", err.context.reason)
  self:assert_equal(1, #support.packets(stream:written()))
  self:assert_nil(stream:written():find("pencil", 1, true))
  self:assert_true(stream.closed)
end

function T:test_tls_is_negotiated_before_the_response_and_the_full_authentication_sends_the_password_over_it()
  local upgraded
  local inner = server(support.handshake(), { nil })
  local secure = server(support.handshake(), {})
  local index = 0
  local answers = { support.more_data(auth.PERFORM_FULL_AUTH), support.ok() }
  secure._responder = function(written)
    local packets = support.packets(written)
    index = index + 1
    return support.framed(answers[index], (packets[#packets].sequence + 1) & 0xff)
  end
  secure._incoming = {}
  local connection = Connection.establish(inner, options({ tls = true, tls_upgrade = function(stream)
    upgraded = stream
    return secure
  end }))
  self:assert_true(connection:is_secure())
  -- the SSL request: 32 bytes, sequence 1, in the clear
  local clear = support.packets(inner:written())
  self:assert_equal(1, #clear)
  self:assert_equal(1, clear[1].sequence)
  self:assert_equal(32, #clear[1].payload)
  self:assert_true(string.unpack("<I4", clear[1].payload) & C.SSL ~= 0)
  self:assert_equal(inner, upgraded)
  -- the response (sequence 2) and the cleartext password (sequence 4) went over the encrypted stream
  local encrypted = support.packets(secure:written())
  self:assert_equal(2, #encrypted)
  self:assert_equal(2, encrypted[1].sequence)
  self:assert_true(string.unpack("<I4", encrypted[1].payload) & C.SSL ~= 0)
  self:assert_equal(4, encrypted[2].sequence)
  self:assert_equal("pencil\0", encrypted[2].payload)
  self:assert_nil(inner:written():find("pencil", 1, true))
end

function T:test_required_tls_that_the_server_lacks_is_an_error_and_preferred_tls_falls_back()
  local caps = messages.BASE_CAPABILITIES
  local stream = server(support.handshake({ capabilities = caps }), {})
  local ok, err = pcall(Connection.establish, stream, options({ tls = true }))
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal("tls_unsupported", err.context.reason)
  self:assert_equal("", stream:written())
  local plain = server(support.handshake({ capabilities = caps }), { support.ok() })
  local connection = Connection.establish(plain, options({ tls = "prefer" }))
  self:assert_false(connection:is_secure())
  connection:close()
end

function T:test_a_rejected_login_is_an_authentication_error()
  local stream = server(support.handshake(), { support.err(1045, "28000", "Access denied for user 'bob'@'h'") })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, errors.AuthenticationError))
  self:assert_equal(1045, err.context.native_code)
  self:assert_true(stream.closed)
end

function T:test_an_error_instead_of_the_handshake_is_mapped()
  local stream = ScriptedStream({ replies = { support.framed(support.err(1040, nil, "Too many connections"), 0) } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal(1040, err.context.native_code)
end

function T:test_mariadb_is_detected_and_quit_says_goodbye()
  local stream = server(support.handshake({ version = "5.5.5-10.11.6-MariaDB" }), { support.ok() })
  local connection = Connection.establish(stream, options())
  self:assert_true(connection:is_mariadb())
  self:assert_equal("10.11.6-MariaDB", connection:server_version())
  connection:quit()
  connection:quit()
  local sent = support.packets(stream:written())
  self:assert_equal("\1", sent[#sent].payload)
  self:assert_equal(0, sent[#sent].sequence)
  self:assert_true(connection:is_closed())
end

return T
