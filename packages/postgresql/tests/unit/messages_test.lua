-- The message codec of protocol v3: the bytes of the encoders, the decoders, and every refusal of a malformed message.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local messages = require("hecate.postgresql.messages")
local backend = require("hecate.postgresql.backend")
local ScriptedStream = require("hecate.postgresql.scripted")
local errors = require("hecate.postgresql.errors")
local T = test.Case("PostgresqlMessagesTest")

local function bytes(...) return string.char(...) end

function T:test_startup_message_is_the_version_and_the_parameters_with_user_first()
  local wire = messages.startup({ user = "bob", database = "app", client_encoding = "UTF8" })
  local body = "\0\3\0\0" .. "user\0bob\0" .. "client_encoding\0UTF8\0" .. "database\0app\0" .. "\0"
  self:assert_equal(string.pack(">I4", #body + 4) .. body, wire)
end

function T:test_startup_refuses_a_missing_user_and_a_nul_byte()
  self:assert_error(function() messages.startup({}) end, { class = core.ArgumentError })
  self:assert_error(function() messages.startup({ user = "a\0b" }) end, { class = core.ArgumentError })
end

function T:test_ssl_request_and_cancel_request_are_fixed_frames()
  self:assert_equal("\0\0\0\8\4\210\22\47", messages.ssl_request())
  self:assert_equal("\0\0\0\16\4\210\22\46\0\0\1\0\1\2\3\4", messages.cancel_request(256, "\1\2\3\4"))
end

function T:test_simple_frames_have_their_type_and_length()
  self:assert_equal("Q\0\0\0\13SELECT 1\0", messages.query("SELECT 1"))
  self:assert_equal("S\0\0\0\4", messages.sync())
  self:assert_equal("X\0\0\0\4", messages.terminate())
  self:assert_equal("H\0\0\0\4", messages.flush())
  self:assert_equal("c\0\0\0\4", messages.copy_done())
  self:assert_equal("d\0\0\0\7abc", messages.copy_data("abc"))
  self:assert_equal("f\0\0\0\7no\0", messages.copy_fail("no"))
  self:assert_equal("p\0\0\0\11secret\0", messages.password("secret"))
end

function T:test_a_statement_with_a_nul_byte_is_refused_before_it_is_sent()
  self:assert_error(function() messages.query("SELECT 1\0; DROP TABLE t") end, { class = core.ArgumentError })
  self:assert_error(function() messages.parse("s\0", "SELECT 1") end, { class = core.ArgumentError })
end

function T:test_sasl_initial_response_carries_the_mechanism_and_the_length_of_the_data()
  self:assert_equal("p\0\0\0\24SCRAM-SHA-256\0\0\0\0\2hi", messages.sasl_initial_response("SCRAM-SHA-256", "hi"))
  self:assert_equal("p\0\0\0\6hi", messages.sasl_response("hi"))
end

function T:test_parse_bind_describe_execute_close()
  self:assert_equal("P\0\0\0\23s1\0SELECT $1\0\0\1\0\0\0\23", messages.parse("s1", "SELECT $1", { 23 }))
  self:assert_equal("D\0\0\0\8Ss1\0", messages.describe("S", "s1"))
  self:assert_equal("E\0\0\0\9\0\0\0\0\5", messages.execute("", 5))
  self:assert_equal("C\0\0\0\7Ps\0", messages.close("P", "s"))
  -- portal "", statement "s", one text format, values 'ab' and NULL, binary results
  local expected = "\0s\0" .. "\0\1\0\0" .. "\0\2" .. "\0\0\0\2ab" .. "\255\255\255\255" .. "\0\1\0\1"
  self:assert_equal("B" .. string.pack(">I4", #expected + 4) .. expected, messages.bind("", "s", { 0 }, { "ab", false }, { 1 }))
end

function T:test_decode_authentication_requests()
  local function auth(wire)
    local tag, message = messages.read(net.BufferedReader(ScriptedStream({ replies = { wire } })))
    return tag, message
  end
  do
    local tag, message = auth(backend.auth_ok())
    self:assert_equal("R", tag)
    self:assert_equal(0, message.code)
    self:assert_equal(5, select(2, auth(backend.auth_md5("abcd"))).code)
    self:assert_equal("abcd", select(2, auth(backend.auth_md5("abcd"))).salt)
    local sasl = select(2, auth(backend.auth_sasl({ "SCRAM-SHA-256-PLUS", "SCRAM-SHA-256" })))
    self:assert_equal(10, sasl.code)
    self:assert_equal("SCRAM-SHA-256", sasl.mechanisms[2])
    self:assert_equal("r=1", select(2, auth(backend.auth_sasl_continue("r=1"))).data)
  end
end

function T:test_decode_session_messages()
  self:assert_equal("TimeZone", messages.decode("S", "TimeZone\0UTC\0").name)
  self:assert_equal("UTC", messages.decode("S", "TimeZone\0UTC\0").value)
  local key = messages.decode("K", "\0\0\1\0abcd")
  self:assert_equal(256, key.pid)
  self:assert_equal("abcd", key.secret)
  self:assert_equal("T", messages.decode("Z", "T").status)
  self:assert_equal("INSERT 0 3", messages.decode("C", "INSERT 0 3\0").command_tag)
  local note = messages.decode("A", "\0\0\0\7chan\0hello\0")
  self:assert_equal(7, note.pid)
  self:assert_equal("chan", note.channel)
  self:assert_equal("hello", note.payload)
end

function T:test_decode_row_description_and_data_row()
  local wire = backend.row_description({ { "id", 23, 1 }, { "name", 25 } })
  local _, body = wire:sub(1, 1), wire:sub(6)
  local description = messages.decode("T", body)
  self:assert_equal(2, #description.fields)
  self:assert_equal("id", description.fields[1].name)
  self:assert_equal(23, description.fields[1].type_oid)
  self:assert_equal(1, description.fields[1].format)
  self:assert_equal(25, description.fields[2].type_oid)
  local row = messages.decode("D", backend.data_row({ "1", false, "" }):sub(6))
  self:assert_equal("1", row[1])
  self:assert_equal(false, row[2])
  self:assert_equal("", row[3])
  self:assert_equal(3, #row)
end

function T:test_decode_error_response_keeps_the_known_fields_and_ignores_the_others()
  local body = "SERROR\0C23505\0Mduplicate key\0Zfuture\0ncons\0\0"
  local fields = messages.decode("E", body)
  self:assert_equal("ERROR", fields.severity)
  self:assert_equal("23505", fields.sqlstate)
  self:assert_equal("duplicate key", fields.message)
  self:assert_equal("cons", fields.constraint)
end

function T:test_decode_parameter_description_copy_responses_and_negotiation()
  self:assert_equal(25, messages.decode("t", "\0\2\0\0\0\23\0\0\0\25").oids[2])
  local copy = messages.decode("G", "\0\0\2\0\0\0\0")
  self:assert_equal(0, copy.format)
  self:assert_equal(2, #copy.formats)
  self:assert_equal("_pq_.x", messages.decode("v", "\0\3\0\0\0\0\0\1_pq_.x\0").options[1])
  self:assert_equal("raw", messages.decode("d", "raw").data)
end

function T:test_a_malformed_body_raises_a_protocol_violation()
  local function violation(tag, body)
    local ok, err = pcall(messages.decode, tag, body)
    self:assert_false(ok)
    self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code, "tag " .. tag)
    self:assert_true(core.is_instance_of(err, core.ProtocolError))
  end
  violation("Z", "X")
  violation("Z", "II")
  violation("Z", "")
  violation("S", "name\0value") -- no terminator
  violation("S", "a\0b\0extra")
  violation("D", "\0\1\0\0\0\5ab") -- a value longer than the body
  violation("D", "\0\1\255\255\255\254") -- a negative length that is not -1
  violation("T", "\0\1name\0\0\0")
  violation("R", "\0\0\0\99")
  violation("R", "\0\0\0\0extra")
  violation("K", "\0\0\0\1ab")
  violation("1", "x")
  violation("E", "SERROR\0")
  violation("?", "")
  violation("G", "\2\0\0")
end

function T:test_read_reassembles_a_message_split_across_reads()
  do
    local wire = backend.data_row({ "hello", "world" }) .. backend.ready("I")
    local reader = net.BufferedReader(ScriptedStream({ replies = { wire }, chunk_size = 3 }))
    local tag, row = messages.read(reader)
    self:assert_equal("D", tag)
    self:assert_equal("world", row[2])
    local tag2, ready = messages.read(reader)
    self:assert_equal("Z", tag2)
    self:assert_equal("I", ready.status)
  end
end

function T:test_read_refuses_a_length_below_four_and_a_body_over_the_limit()
  do
    local reader = net.BufferedReader(ScriptedStream({ replies = { "Z\0\0\0\3I" } }))
    local ok, err = pcall(messages.read, reader)
    self:assert_false(ok)
    self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
    local big = net.BufferedReader(ScriptedStream({ replies = { "D\0\0\1\0" } }))
    local ok2, err2 = pcall(messages.read, big, 16)
    self:assert_false(ok2)
    self:assert_true(core.is_instance_of(err2, core.ProtocolError))
  end
end

function T:test_read_at_the_end_of_the_stream_raises_end_of_stream()
  do
    local reader = net.BufferedReader(ScriptedStream({ replies = { "Z\0\0" } }))
    local ok, err = pcall(messages.read, reader)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, net.EndOfStreamError))
  end
end

function T:test_a_cancelled_wait_for_the_header_loses_nothing()
  do
    local stream = ScriptedStream({ wait = true })
    local reader = net.BufferedReader(stream)
    stream:push("Z\0\0")
    local ok, err = pcall(reactor.deadline, 0.02, messages.read, reader)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
    stream:push("\0\5I")
    local tag, ready = messages.read(reader)
    self:assert_equal("Z", tag)
    self:assert_equal("I", ready.status)
  end
end

function T:test_names_of_messages()
  self:assert_equal("ReadyForQuery", messages.name_of("Z"))
  self:assert_nil(messages.name_of("?"))
  self:assert_true(errors.ProtocolViolationError ~= nil)
end

return core.finalise(T)
