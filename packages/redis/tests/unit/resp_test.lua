-- The RESP2/RESP3 codec: encoding of commands, decoding of every reply type, and the limits that
-- bound what a peer can make the client allocate.
local test = require("hecate.test")
local core = require("hecate.core")
local net = require("hecate.net")
local resp = require("hecate.redis.resp")
local errors = require("hecate.redis.errors")
local T = test.Case("RespTest")

-- A reader over `chunks`, delivered one per `read` call, so a reply split anywhere is exercised.
local function reader_of(chunks)
  if type(chunks) == "string" then chunks = { chunks } end
  local index = 0
  local stream = {
    read = function() index = index + 1 return chunks[index] end,
    write = function() end, close = function() end, is_closed = function() return false end,
  }
  return net.BufferedReader(stream)
end

local function decode(wire, limits)
  return resp.decode(reader_of(wire), limits)
end

function T:test_encode_writes_an_array_of_bulk_strings()
  self:assert_equal("*3\r\n$3\r\nSET\r\n$1\r\nk\r\n$2\r\n42\r\n", resp.encode({ "SET", "k", 42 }))
  self:assert_equal("*2\r\n$4\r\nECHO\r\n$4\r\na\r\nb\r\n", resp.encode({ "ECHO", "a\r\nb" }))
  self:assert_equal("*2\r\n$3\r\nGET\r\n$0\r\n\r\n", resp.encode({ "GET", "" }))
end

function T:test_encode_writes_floats_with_full_precision_and_refuses_other_types()
  self:assert_equal("*2\r\n$1\r\nX\r\n$3\r\n0.5\r\n", resp.encode({ "X", 0.5 }))
  self:assert_error(function() resp.encode({ "X", true }) end, { class = core.ArgumentError })
  self:assert_error(function() resp.encode({ "X", {} }) end, { class = core.ArgumentError })
  self:assert_error(function() resp.encode({}) end, { class = core.ArgumentError })
end

function T:test_decode_scalars()
  self:assert_equal("OK", decode("+OK\r\n"))
  self:assert_equal(42, decode(":42\r\n"))
  self:assert_equal(-7, decode(":-7\r\n"))
  self:assert_equal("hello", decode("$5\r\nhello\r\n"))
  self:assert_equal("", decode("$0\r\n\r\n"))
  self:assert_equal("a\r\nb", decode("$4\r\na\r\nb\r\n"))
  self:assert_nil(decode("$-1\r\n"))
  self:assert_nil(decode("*-1\r\n"))
  self:assert_nil(decode("_\r\n"))
  self:assert_equal(true, decode("#t\r\n"))
  self:assert_equal(false, decode("#f\r\n"))
  self:assert_equal("3492890328409238509324850943850943825024385", decode("(3492890328409238509324850943850943825024385\r\n"))
  self:assert_equal("hello", decode("=9\r\ntxt:hello\r\n"))
end

function T:test_decode_doubles()
  self:assert_equal(1.5, decode(",1.5\r\n"))
  self:assert_equal("float", math.type(decode(",10\r\n")))
  self:assert_equal(math.huge, decode(",inf\r\n"))
  self:assert_equal(-math.huge, decode(",-inf\r\n"))
  local nan = decode(",nan\r\n")
  self:assert_true(nan ~= nan)
  self:assert_error(function() decode(",0x10\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode(",abc\r\n") end, { class = core.ProtocolError })
end

function T:test_decode_aggregates()
  local list = decode("*3\r\n:1\r\n$1\r\na\r\n_\r\n")
  self:assert_equal(1, list[1])
  self:assert_equal("a", list[2])
  self:assert_true(list[3] == resp.null)
  self:assert_equal(3, #list)
  local map = decode("%2\r\n+a\r\n:1\r\n+b\r\n*1\r\n:2\r\n")
  self:assert_equal(1, map.a)
  self:assert_equal(2, map.b[1])
  local set = decode("~2\r\n+x\r\n+y\r\n")
  self:assert_equal("x", set[1])
  self:assert_equal("y", set[2])
  self:assert_equal(0, #decode("*0\r\n"))
end

function T:test_decode_an_attribute_is_skipped()
  self:assert_equal(7, decode("|1\r\n+ttl\r\n:3600\r\n:7\r\n"))
end

function T:test_decode_an_error_reply_is_a_value_with_its_kind()
  local err = decode("-WRONGTYPE Operation against a key\r\n")
  self:assert_true(core.is_instance_of(err, errors.RedisError))
  self:assert_equal("WRONGTYPE", err.context.kind)
  self:assert_equal("WRONGTYPE Operation against a key", err.message)
  local blob = decode("!21\r\nSYNTAX invalid syntax\r\n")
  self:assert_equal("SYNTAX", blob.context.kind)
  local inside = decode("*2\r\n:1\r\n-ERR boom\r\n")
  self:assert_true(core.is_instance_of(inside[2], errors.RedisError))
end

function T:test_the_text_of_an_error_reply_is_cleaned_and_capped()
  local blob = "ERR\n\27[31mred\r\nforged line\0" .. string.rep("x", 2000)
  local err = decode("!" .. #blob .. "\r\n" .. blob .. "\r\n")
  self:assert_equal("ERR", err.context.kind)
  self:assert_true(err.message:find("%c") == nil)
  self:assert_equal(512, #err.message)
  local line = decode("-" .. string.rep("K", 2000) .. "\27 text\r\n")
  self:assert_equal(512, #line.context.kind)
  self:assert_equal(512, #line.message)
end

function T:test_decode_a_push_is_flagged()
  local value, is_push = decode(">3\r\n+message\r\n+news\r\n+hi\r\n")
  self:assert_true(is_push)
  self:assert_equal("message", value.kind)
  self:assert_equal("hi", value.items[3])
  local _, plain = decode("*1\r\n+x\r\n")
  self:assert_nil(plain)
end

function T:test_decode_survives_any_chunking()
  local wire = "*2\r\n$5\r\nhello\r\n%1\r\n+k\r\n:9\r\n"
  local chunks = {}
  for i = 1, #wire do chunks[i] = wire:sub(i, i) end
  local value = resp.decode(reader_of(chunks))
  self:assert_equal("hello", value[1])
  self:assert_equal(9, value[2].k)
end

function T:test_decode_reads_replies_one_after_the_other()
  local reader = reader_of("+A\r\n:2\r\n")
  self:assert_equal("A", resp.decode(reader))
  self:assert_equal(2, resp.decode(reader))
end

function T:test_decode_refuses_malformed_input()
  self:assert_error(function() decode("?x\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode(":12a\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode("$abc\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode("$-5\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode("$3\r\nabcXY") end, { class = core.ProtocolError })
  self:assert_error(function() decode("#x\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode("=3\r\nabc\r\n") end, { class = core.ProtocolError })
end

function T:test_decode_a_stream_ending_inside_a_reply_raises()
  self:assert_error(function() decode("$10\r\nabc") end, { class = core.NetworkError })
  self:assert_error(function() decode("*2\r\n:1\r\n") end, { class = core.NetworkError })
  self:assert_error(function() decode("") end, { class = core.NetworkError })
end

function T:test_decode_enforces_the_limits()
  self:assert_error(function() decode("$11\r\nhello world\r\n", { string_bytes = 10 }) end, { class = core.ProtocolError })
  self:assert_error(function() decode("*100\r\n", { elements = 10 }) end, { class = core.ProtocolError })
  self:assert_error(function() decode(string.rep("*1\r\n", 40) .. ":1\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode("*1\r\n*1\r\n:1\r\n", { depth = 1 }) end, { class = core.ProtocolError })
  -- a huge declared length is refused before anything is allocated
  self:assert_error(function() decode("$9999999999\r\n") end, { class = core.ProtocolError })
  self:assert_error(function() decode("*9999999999\r\n") end, { class = core.ProtocolError })
end

function T:test_the_strings_sent_as_lines_share_the_byte_budget_of_a_reply()
  for _, tag in ipairs({ "+", "-", "(" }) do
    local wire = "*3\r\n" .. string.rep(tag .. "123456\r\n", 3)
    self:assert_error(function() decode(wire, { string_bytes = 10 }) end, { class = core.ProtocolError })
  end
end

function T:test_a_protocol_error_does_not_quote_what_the_server_sent()
  for _, wire in ipairs({ ":canary-secret\r\n", "$canary-secret\r\n", ",canary-secret\r\n" }) do
    local err = self:assert_error(function() decode(wire) end, { class = core.ProtocolError })
    self:assert_true(err.message:find("canary", 1, true) == nil)
  end
end

return T
