-- Startup, transport security and authentication, with the server played on a scripted in-memory stream.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local Connection = require("hecate.postgresql.connection")
local backend = require("hecate.postgresql.backend")
local messages = require("hecate.postgresql.messages")
local scram = require("hecate.postgresql.scram")
local crypto = require("hecate.postgresql.crypto")
local ScriptedStream = require("hecate.postgresql.scripted")
local T = test.Case("PostgresqlStartupTest")

local function ready_tail(extra)
  return (extra or "") .. backend.parameter_status("server_version", "16.2") .. backend.parameter_status("client_encoding", "UTF8")
    .. backend.backend_key_data(4242, "\1\2\3\4") .. backend.ready("I")
end

local function options(extra)
  local o = { user = "bob", password = "pencil", database = "app", host = "db.example", port = 5432 }
  for k, v in pairs(extra or {}) do o[k] = v end
  if o.password == false then o.password = nil end
  return o
end

function T:test_a_trust_login_reads_the_session_parameters_and_the_backend_key()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), ready_tail() }, chunk_size = 7 })
  local connection = Connection.establish(stream, options())
  self:assert_equal("16.2", connection:server_version())
  self:assert_equal("UTF8", connection:parameter("client_encoding"))
  self:assert_equal(4242, connection:backend_pid())
  self:assert_equal("idle", connection:transaction_status())
  self:assert_false(connection:is_secure())
  self:assert_equal("16.2", connection:parameters().server_version)
  -- what was sent: the startup message with the encoding and date style the codecs rely on
  local sent = stream:written()
  self:assert_match("user%z" .. "bob%z", sent)
  self:assert_match("client_encoding%zUTF8%z", sent)
  self:assert_match("DateStyle%zISO, MDY%z", sent)
  self:assert_match("standard_conforming_strings%zon%z", sent)
  self:assert_match("database%zapp%z", sent)
  self:assert_nil(sent:find("pencil", 1, true))
  connection:close()
end

function T:test_close_is_idempotent_and_terminate_says_goodbye()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(stream, options())
  connection:close()
  connection:close()
  self:assert_true(connection:is_closed())
  self:assert_true(stream.closed)
  self:assert_equal(1, #stream.writes)
  local polite = ScriptedStream({ replies = { backend.auth_ok(), ready_tail() } })
  local other = Connection.establish(polite, options())
  other:terminate()
  self:assert_true(polite.closed)
  self:assert_equal(messages.terminate(), polite.writes[#polite.writes])
end

function T:test_a_refused_login_is_an_authentication_error_and_closes_the_stream()
  local stream = ScriptedStream({ replies = { backend.error_response({ sqlstate = "28P01",
    message = 'password authentication failed for user "bob"' }) } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.AuthenticationError", err.code)
  self:assert_equal("rejected", err.context.reason)
  self:assert_equal("28P01", err.context.sqlstate)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_true(stream.closed)
end

function T:test_another_startup_error_is_a_database_error_of_its_class()
  local stream = ScriptedStream({ replies = { backend.error_response({ sqlstate = "3D000", message = 'database "x" does not exist' }) } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.DatabaseError))
  self:assert_equal("3D000", err.context.sqlstate)
end

function T:test_md5_login_is_unsupported_with_a_clear_error()
  local stream = ScriptedStream({ replies = { backend.auth_md5("salt") } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("unsupported_method", err.context.reason)
  self:assert_equal("md5", err.context.method)
  self:assert_match("scram%-sha%-256", err.message)
  self:assert_true(stream.closed)
  self:assert_nil(stream:written():find("pencil", 1, true))
end

function T:test_other_methods_are_unsupported()
  local stream = ScriptedStream({ replies = { backend.auth_gss() } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("unsupported_method", err.context.reason)
end

function T:test_cleartext_password_is_refused_on_a_plain_connection_unless_allowed()
  local stream = ScriptedStream({ replies = { backend.auth_cleartext() } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("cleartext_refused", err.context.reason)
  self:assert_nil(stream:written():find("pencil", 1, true))
  local allowed = ScriptedStream({ replies = { backend.auth_cleartext(), backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(allowed, options({ allow_cleartext_auth = true }))
  self:assert_equal(messages.password("pencil"), allowed.writes[2])
  connection:close()
end

function T:test_the_password_is_not_kept_after_login()
  local stream = ScriptedStream({ replies = { backend.auth_cleartext(), backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(stream, options({ allow_cleartext_auth = true }))
  self:assert_nil(connection._options.password)
  connection:close()
end

function T:test_a_password_is_required_when_the_server_asks_for_one()
  local ok, err = pcall(Connection.establish, ScriptedStream({ replies = { backend.auth_sasl({ "SCRAM-SHA-256" }) } }),
    options({ password = false }))
  self:assert_false(ok)
  self:assert_equal("password_required", err.context.reason)
end

function T:test_sasl_without_scram_sha_256_is_unsupported()
  local stream = ScriptedStream({ replies = { backend.auth_sasl({ "SCRAM-SHA-256-PLUS" }) } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("unsupported_method", err.context.reason)
end

-- The server side of SCRAM-SHA-256 for a stored password.
local function scram_server(password, iterations, tamper)
  local salt, stage, state = "0123456789abcdef", 0, {}
  return function(data)
    stage = stage + 1
    if stage == 1 then return backend.auth_sasl({ "SCRAM-SHA-256" }) end
    if stage == 2 then
      local first = data:match("SCRAM%-SHA%-256%z%Z%Z%Z%Z?(n,,.*)$") or data:match("(n,,n=.*)$")
      state.bare = first:sub(4)
      state.nonce = state.bare:match("r=(.*)$") .. "srvNONCE"
      state.first = ("r=%s,s=%s,i=%d"):format(state.nonce, scram.base64_encode(salt), iterations)
      return backend.auth_sasl_continue(state.first)
    end
    local final = data:sub(6)
    local without_proof, proof = final:match("^(.*),p=(.*)$")
    local salted = crypto.pbkdf2_sha256(password, salt, iterations)
    local client_key = crypto.hmac_sha256(salted, "Client Key")
    local auth_message = state.bare .. "," .. state.first .. "," .. without_proof
    local signature = crypto.hmac_sha256(crypto.sha256(client_key), auth_message)
    local expected = {}
    for i = 1, 32 do expected[i] = string.char(client_key:byte(i) ~ signature:byte(i)) end
    if scram.base64_decode(proof) ~= table.concat(expected) then
      return backend.error_response({ sqlstate = "28P01", message = "password authentication failed" })
    end
    local server_signature = crypto.hmac_sha256(crypto.hmac_sha256(salted, "Server Key"), auth_message)
    if tamper then server_signature = string.rep("x", 32) end
    return backend.auth_sasl_final("v=" .. scram.base64_encode(server_signature)) .. backend.auth_ok() .. ready_tail()
  end
end

local function with_library(fn)
  if not crypto.available() then
    print("SKIP: luasodium is not installed")
    return
  end
  fn()
end

function T:test_scram_sha_256_login_succeeds_with_the_right_password()
  with_library(function()
    local stream = ScriptedStream({ responder = scram_server("pencil", 4096) })
    local connection = Connection.establish(stream, options())
    self:assert_equal("16.2", connection:server_version())
    self:assert_nil(stream:written():find("pencil", 1, true))
    connection:close()
  end)
end

function T:test_scram_sha_256_login_fails_with_the_wrong_password_without_leaking_it()
  with_library(function()
    local stream = ScriptedStream({ responder = scram_server("pencil", 4096) })
    local ok, err = pcall(Connection.establish, stream, options({ password = "wrong-password" }))
    self:assert_false(ok)
    self:assert_equal("rejected", err.context.reason)
    self:assert_nil(stream:written():find("wrong-password", 1, true))
    self:assert_nil(err.message:find("wrong-password", 1, true))
  end)
end

function T:test_a_server_that_cannot_prove_the_verifier_is_not_trusted()
  with_library(function()
    local stream = ScriptedStream({ responder = scram_server("pencil", 4096, true) })
    local ok, err = pcall(Connection.establish, stream, options())
    self:assert_false(ok)
    self:assert_equal("server_not_verified", err.context.reason)
    self:assert_true(stream.closed)
  end)
end

function T:test_a_server_that_skips_the_proof_is_not_trusted()
  with_library(function()
    local stream = ScriptedStream({ replies = { backend.auth_sasl({ "SCRAM-SHA-256" }), backend.auth_ok(), ready_tail() } })
    local ok, err = pcall(Connection.establish, stream, options())
    self:assert_false(ok)
    self:assert_equal("server_not_verified", err.context.reason)
  end)
end

function T:test_an_excessive_iteration_count_is_refused()
  with_library(function()
    local stream = ScriptedStream({ responder = scram_server("pencil", scram.MAX_ITERATIONS + 1) })
    local ok, err = pcall(Connection.establish, stream, options())
    self:assert_false(ok)
    self:assert_equal("scram_failed", err.context.reason)
  end)
end

function T:test_a_message_that_cannot_occur_at_startup_is_a_protocol_violation_and_closes()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.data_row({ "x" }) } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
  self:assert_true(stream.closed)
end

function T:test_the_end_of_the_stream_during_startup_is_an_error_and_closes()
  local stream = ScriptedStream({ replies = { backend.auth_ok() } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.NetworkError))
  self:assert_true(stream.closed)
end

function T:test_a_server_that_does_not_use_utf8_is_refused()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("client_encoding", "LATIN1"),
    backend.ready("I") } })
  local ok, err = pcall(Connection.establish, stream, options())
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal("client_encoding", err.context.reason)
end

function T:test_notices_during_startup_reach_the_callback_without_detail()
  local seen = {}
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.notice({ sqlstate = "01000", message = "careful",
    detail = "Key (email)=(a@b.c)" }), ready_tail() } })
  local connection = Connection.establish(stream, options({ on_notice = function(n) seen[#seen + 1] = n end }))
  self:assert_equal(1, #seen)
  self:assert_equal("careful", seen[1].message)
  self:assert_nil(seen[1].detail)
  connection:close()
end

-- TLS (SSLRequest) -------------------------------------------------------------------------------------------

function T:test_tls_sends_the_ssl_request_first_and_upgrades_on_s()
  local stream = ScriptedStream({ replies = { "S" } })
  local secured = ScriptedStream({ replies = { backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(stream, options({ tls = true, tls_upgrade = function(raw)
    self:assert_equal(raw, stream)
    return secured
  end }))
  self:assert_equal(messages.ssl_request(), stream.writes[1])
  self:assert_equal(1, #stream.writes)
  self:assert_true(connection:is_secure())
  self:assert_match("user%zbob", secured:written())
  connection:close()
end

function T:test_tls_allows_a_cleartext_password_login_because_the_channel_is_encrypted()
  local stream = ScriptedStream({ replies = { "S" } })
  local secured = ScriptedStream({ replies = { backend.auth_cleartext(), backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(stream, options({ tls = true, tls_upgrade = function() return secured end }))
  self:assert_equal(messages.password("pencil"), secured.writes[2])
  connection:close()
end

function T:test_prefer_falls_back_to_plain_on_n_and_require_does_not()
  local plain = ScriptedStream({ replies = { "N", backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(plain, options({ tls = "prefer" }))
  self:assert_false(connection:is_secure())
  connection:close()
  local required = ScriptedStream({ replies = { "N" } })
  local ok, err = pcall(Connection.establish, required, options({ tls = true }))
  self:assert_false(ok)
  self:assert_equal("tls_unsupported", err.context.reason)
  self:assert_true(required.closed)
end

function T:test_an_answer_to_the_ssl_request_that_is_neither_s_nor_n_is_a_protocol_violation()
  local stream = ScriptedStream({ replies = { "E" } })
  local ok, err = pcall(Connection.establish, stream, options({ tls = "prefer" }))
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
  self:assert_true(stream.closed)
end

function T:test_tls_disabled_sends_no_ssl_request()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(stream, options({ tls = false }))
  self:assert_equal(messages.startup({ user = "bob", client_encoding = "UTF8", database = "app", DateStyle = "ISO, MDY",
    standard_conforming_strings = "on" }), stream.writes[1])
  connection:close()
end


function T:test_the_startup_reads_only_small_messages_until_the_first_ready_for_query()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("big", string.rep("x", 70000)), ready_tail() } })
  local ok, err = pcall(Connection.establish, stream, options({ max_message_size = 1024 * 1024 }))
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ProtocolError))
  self:assert_true(stream.closed)
  -- the configured limit applies once the session is open
  local fine = ScriptedStream({ replies = { backend.auth_ok(), ready_tail() } })
  local connection = Connection.establish(fine, options({ max_message_size = 1024 * 1024 }))
  self:assert_equal(1024 * 1024, connection._max_message)
  connection:close()
end

function T:test_an_authentication_request_after_authentication_ok_is_a_protocol_violation()
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.auth_cleartext(), ready_tail() } })
  local ok, err = pcall(Connection.establish, stream, options({ allow_cleartext_auth = true }))
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
  self:assert_true(stream.closed)
end

function T:test_a_fatal_error_in_the_middle_of_the_exchange_closes_the_stream()
  local stream = ScriptedStream({ replies = { backend.auth_cleartext(), backend.error_response({ severity = "FATAL",
    sqlstate = "57P03", message = "the database system is starting up" }) } })
  local ok, err = pcall(Connection.establish, stream, options({ allow_cleartext_auth = true }))
  self:assert_false(ok)
  self:assert_equal("57P03", err.context.sqlstate)
  self:assert_true(stream.closed)
end

function T:test_an_unexpected_second_sasl_continue_is_refused()
  with_library(function()
    local stream = ScriptedStream({ replies = { backend.auth_sasl({ "SCRAM-SHA-256" }), backend.auth_sasl_continue("r=x,s=AAAA,i=4096"),
      backend.auth_sasl_continue("r=x,s=AAAA,i=4096") } })
    local ok = pcall(Connection.establish, stream, options())
    self:assert_false(ok)
    self:assert_true(stream.closed)
  end)
end

function T:test_the_default_iteration_limit_is_100000()
  self:assert_equal(100000, scram.MAX_ITERATIONS)
end

return core.finalise(T)
