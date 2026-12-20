-- The packet codec: length-encoded values, framing, splitting at 16 MiB, sequence ids.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local packet = require("hecate.mysql.packet")
local errors = require("hecate.mysql.errors")
local ScriptedStream = require("hecate.mysql.scripted")
local support = require("hecate.mysql.testing")
local T = test.Case("MysqlPacketTest")

function T:test_lenenc_integers_round_trip_at_every_boundary()
  for _, value in ipairs({ 0, 250, 251, 0xffff, 0x10000, 0xffffff, 0x1000000, 0x7fffffff, 1 << 40 }) do
    local bytes = packet.lenenc_int(value)
    local decoded, nxt = packet.read_lenenc_int(bytes .. "x", 1)
    self:assert_equal(value, decoded)
    self:assert_equal(#bytes + 1, nxt)
  end
  self:assert_equal(1, #packet.lenenc_int(250))
  self:assert_equal("\252\251\0", packet.lenenc_int(251))
  self:assert_equal(4, #packet.lenenc_int(0x10000))
  self:assert_equal(9, #packet.lenenc_int(0x1000000))
end

function T:test_the_null_marker_and_the_err_marker()
  local value, nxt = packet.read_lenenc_int("\251", 1)
  self:assert_nil(value)
  self:assert_equal(2, nxt)
  local ok, err = pcall(packet.read_lenenc_int, "\255", 1)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, errors.ProtocolViolationError))
end

function T:test_lenenc_strings()
  local text = string.rep("x", 300)
  local value, nxt = packet.read_lenenc_string(packet.lenenc_string(text) .. "!", 1)
  self:assert_equal(text, value)
  self:assert_equal(304, nxt)
  self:assert_nil((packet.read_lenenc_string("\251", 1)))
end

function T:test_truncated_values_are_protocol_violations()
  for _, bytes in ipairs({ "", "\252\1", "\253\1\2", "\254\1\2\3", "\5abc" }) do
    local ok, err = pcall(packet.read_lenenc_string, bytes, 1)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, errors.ProtocolViolationError))
    self:assert_equal("truncated", err and err.context.reason)
  end
  local ok, err = pcall(packet.read_nul_string, "abc", 1)
  self:assert_false(ok)
  self:assert_equal("truncated", err.context.reason)
  self:assert_equal("abc", (packet.read_nul_string("abc", 1, true)))
end

function T:test_a_small_payload_is_one_packet_and_sequence_ids_count_on()
  local bytes, nxt = packet.frame("hello", 3)
  self:assert_equal("\5\0\0\3hello", bytes)
  self:assert_equal(4, nxt)
  local _, wrapped = packet.frame("x", 255)
  self:assert_equal(0, wrapped)
end

function T:test_a_payload_of_16_mib_minus_1_ends_with_an_empty_packet()
  local payload = string.rep("a", packet.MAX_PAYLOAD)
  local bytes, nxt = packet.frame(payload, 0)
  self:assert_equal(2, nxt)
  local packets = support.packets(bytes)
  self:assert_equal(2, #packets)
  self:assert_equal(packet.MAX_PAYLOAD, #packets[1].payload)
  self:assert_equal(0, #packets[2].payload)
  self:assert_equal(1, packets[2].sequence)
end

function T:test_a_larger_payload_is_split_and_reassembled()
  local payload = string.rep("b", packet.MAX_PAYLOAD + 10)
  local stream = ScriptedStream({ replies = { (packet.frame(payload, 0)) }, chunk_size = 1 << 20 })
  local channel = packet.Channel(stream)
  self:assert_true(channel:read_packet() == payload)
  self:assert_equal(2, channel:sequence())
end

function T:test_packets_split_across_reads_are_reassembled()
  local stream = ScriptedStream({ replies = { support.framed("abc", 0) .. support.framed("defgh", 1) }, chunk_size = 3 })
  local channel = packet.Channel(stream)
  self:assert_equal("abc", channel:read_packet())
  self:assert_equal("defgh", channel:read_packet())
end

function T:test_a_wrong_sequence_id_is_refused()
  local stream = ScriptedStream({ replies = { support.framed("abc", 5) } })
  local ok, err = pcall(packet.Channel(stream).read_packet, packet.Channel(stream))
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, errors.ProtocolViolationError))
  self:assert_equal("bad_sequence", err.context.reason)
end

function T:test_the_packet_size_limit_applies_to_the_reassembled_payload()
  local stream = ScriptedStream({ replies = { support.framed("abcdef", 0) } })
  local channel = packet.Channel(stream, { max_packet_size = 5 })
  local ok, err = pcall(channel.read_packet, channel)
  self:assert_false(ok)
  self:assert_equal("packet_too_large", err.context.reason)
end

function T:test_a_connection_closed_in_a_packet_is_a_connection_error()
  local stream = ScriptedStream({ replies = { "\5\0\0\0ab" } })
  local channel = packet.Channel(stream)
  local ok, err = pcall(channel.read_packet, channel)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
end

function T:test_write_packet_numbers_and_reset_restarts()
  local stream = ScriptedStream()
  local channel = packet.Channel(stream)
  channel:write_packet("a")
  channel:write_packet("b")
  channel:reset_sequence()
  channel:write_packet("c")
  local packets = support.packets(stream:written())
  self:assert_equal(0, packets[1].sequence)
  self:assert_equal(1, packets[2].sequence)
  self:assert_equal(0, packets[3].sequence)
end

function T:test_the_channel_never_reads_ahead_of_the_packet_it_was_asked_for()
  local stream = ScriptedStream({ replies = { support.framed("abc", 0) .. "EXTRA" } })
  local channel = packet.Channel(stream)
  channel:read_packet()
  -- bytes after the packet stay in the stream: what follows the TLS request is not taken for protocol data (CVE-2021-23222 class)
  self:assert_equal("EXTRA", stream:read())
end

return T
