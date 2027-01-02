---@diagnostic disable: param-type-mismatch  -- the tests pass invalid arguments on purpose
-- The BSON codec (bsonspec.org, version 1.1): every type, the order of keys, the round trip of types that Lua
-- lacks, and the refusal of malformed input.
local test = require("hecate.test")
local core = require("hecate.core")
local mongodb = require("hecate.mongodb")
local bson = require("hecate.mongodb.bson")
local T = test.Case("BsonTest")

local function bytes(hex)
  return (hex:gsub("%s", ""):gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end

-- A document holding one element of `type` named "a" with the payload `payload`.
local function one(type, payload)
  local body = string.char(type) .. "a\0" .. payload
  return string.pack("<i4", #body + 5) .. body .. "\0"
end

local function assert_same_bytes(case, wire)
  case:assert_equal(wire, bson.encode(bson.decode(wire)))
end

function T:test_the_entry_point_exports_the_codec()
  self:assert_equal(bson, mongodb.bson)
end

function T:test_the_examples_of_the_specification()
  local hello = bytes("16000000 02 68656c6c6f00 06000000 776f726c6400 00")
  self:assert_equal(hello, bson.encode({ hello = "world" }))
  self:assert_equal("world", bson.decode(hello).hello)
  local awesome = bytes("31000000 04 42534f4e00 26000000 02 3000 08000000 617765736f6d6500 "
    .. "01 3100 3333333333331440 10 3200 c2070000 00 00")
  self:assert_equal(awesome, bson.encode({ BSON = { "awesome", 5.05, 1986 } }))
  assert_same_bytes(self, awesome)
end

function T:test_numbers_keep_their_type()
  self:assert_equal(one(0x10, string.pack("<i4", 2147483647)), bson.encode({ a = 2147483647 }))
  self:assert_equal(one(0x10, string.pack("<i4", -2147483648)), bson.encode({ a = -2147483648 }))
  self:assert_equal(one(0x12, string.pack("<i8", 2147483648)), bson.encode({ a = 2147483648 }))
  self:assert_equal(one(0x01, string.pack("<d", 1)), bson.encode({ a = 1.0 }))
  self:assert_equal(one(0x12, string.pack("<i8", 5)), bson.encode({ a = bson.int64(5) }))
  self:assert_equal("integer", math.type(bson.decode(one(0x12, string.pack("<i8", 5))).a))
  self:assert_equal("float", math.type(bson.decode(one(0x01, string.pack("<d", 1))).a))
end

function T:test_a_small_int64_stays_int64_when_written_back()
  local wire = one(0x12, string.pack("<i8", 5))
  assert_same_bytes(self, wire)
  local document = bson.decode(wire)
  document.a = document.a + 1
  self:assert_equal(one(0x12, string.pack("<i8", 6)), bson.encode(document))
end

function T:test_an_int64_keeps_its_type_inside_an_array()
  local element = string.pack("<i8", 1)
  local inner = "\x120\0" .. element
  local wire = one(0x04, string.pack("<i4", #inner + 5) .. inner .. "\0")
  assert_same_bytes(self, wire)
end

function T:test_document_keeps_the_order_given()
  local command = bson.document("find", "users", "filter", { active = true }, "limit", 1)
  self:assert_equal("users", command.find)
  local wire = bson.encode(command)
  self:assert_equal("find", wire:sub(6, 9))
  assert_same_bytes(self, wire)
  self:assert_true(wire:find("filter", 1, true) < wire:find("limit", 1, true))
end

function T:test_keys_added_later_follow_the_recorded_ones_and_removed_keys_are_left_out()
  local document = bson.document("z", 1, "y", 2)
  document.b, document.a, document.y = 3, 4, nil
  self:assert_equal(bson.encode(bson.document("z", 1, "a", 4, "b", 3)), bson.encode(document))
end

function T:test_a_plain_table_is_written_with_sorted_keys()
  self:assert_equal(bson.encode(bson.document("a", 1, "b", 2, "c", 3)), bson.encode({ c = 3, a = 1, b = 2 }))
end

function T:test_a_removed_key_set_again_is_written_once()
  local document = bson.document("a", 1, "b", 2)
  document.a = nil
  document.a = 1
  self:assert_equal(bson.encode(bson.document("a", 1, "b", 2)), bson.encode(document))
end

function T:test_empty_arrays_and_documents_are_distinct()
  local wire = bson.encode(bson.document("list", bson.array(), "map", {}))
  self:assert_equal(bytes("1a000000 04 6c69737400 05000000 00 03 6d617000 05000000 00 00"), wire)
  assert_same_bytes(self, wire)
end

function T:test_null_and_booleans()
  local document = bson.decode(bson.encode(bson.document("n", bson.null, "t", true, "f", false)))
  self:assert_equal(bson.null, document.n)
  self:assert_equal(true, document.t)
  self:assert_equal(false, document.f)
end

function T:test_object_ids()
  local id = bson.ObjectId("0123456789abcdef01234567")
  self:assert_equal("0123456789abcdef01234567", id:hex())
  self:assert_equal("0123456789abcdef01234567", tostring(id))
  self:assert_equal(id, bson.decode(bson.encode({ a = id })).a)
  self:assert_equal(bson.ObjectId("0123456789ABCDEF01234567"), id)
  local first, second = bson.ObjectId(), bson.ObjectId()
  self:assert_true(first ~= second)
  self:assert_equal(24, #first:hex())
  self:assert_true(math.abs(first:generation_time() - os.time()) <= 5)
  self:assert_error(function() bson.ObjectId("xyz") end, { class = core.ArgumentError })
end

function T:test_the_other_types_round_trip()
  local values = {
    bson.Binary("\0\1\2"), bson.Binary("old", 2), bson.Binary("0123456789abcdef", 4),
    bson.DateTime(-1), bson.Regex("^a", "xi"), bson.Timestamp(4294967295, 7),
    bson.Decimal128(string.rep("\1", 16)), bson.Code("return 1"), bson.min_key, bson.max_key,
  }
  for _, value in ipairs(values) do
    local wire = bson.encode({ a = value })
    self:assert_equal(value, bson.decode(wire).a)
    assert_same_bytes(self, wire)
  end
  self:assert_equal("ix", bson.Regex("^a", "xi").options)
  self:assert_equal(one(0x05, bytes("07000000 02 03000000 6f6c64")), bson.encode({ a = bson.Binary("old", 2) }))
end

function T:test_the_constructors_refuse_values_out_of_range()
  local refused = {
    function() bson.Binary("x", 256) end,
    function() bson.DateTime(1.5) end,
    function() bson.Regex("a\0", "") end,
    function() bson.Regex("a", "q") end,
    function() bson.Timestamp(-1, 0) end,
    function() bson.Timestamp(0, 4294967296) end,
    function() bson.Decimal128("short") end,
    function() bson.Code(1) end,
    function() bson.int64("1") end,
    function() bson.array({ a = 1 }) end,
    function() bson.document("a") end,
    function() bson.document("a", 1, "a", 2) end,
    function() bson.document(1, 2) end,
  }
  for _, call in ipairs(refused) do self:assert_error(call, { class = core.ArgumentError }) end
end

function T:test_encode_refuses_what_bson_cannot_hold()
  local cycle = {}
  cycle.self = cycle
  local refused = {
    "text",
    { 1, 2 },
    { a = print },
    { a = "\xff" },
    { a = "\xed\xa0\x80" },
    { ["a\0b"] = 1 },
    { a = { 1, nil, 3 } },
    { a = { 1, b = 2 } },
    { [true] = 1 },
    cycle,
    { a = string.rep("x", 16 * 1024 * 1024) },
  }
  for _, value in ipairs(refused) do
    self:assert_error(function() bson.encode(value) end, { class = core.ArgumentError })
  end
end

function T:test_decode_refuses_malformed_input()
  local hello = bytes("16000000 02 68656c6c6f00 06000000 776f726c6400 00")
  local refused = {
    "", "\5\0\0\0", hello:sub(1, -2), hello .. "\0",
    bytes("ffffffff 00"),
    one(0x02, string.pack("<i4", 100) .. "x\0"),
    one(0x02, string.pack("<i4", 0)),
    one(0x02, string.pack("<i4", 2) .. "xy"),
    one(0x02, string.pack("<s4", "\xff\0")),
    one(0x08, "\2"),
    one(0x10, "\1\0"),
    one(0x05, string.pack("<i4", -1) .. "\0"),
    one(0x05, bytes("05000000 02 09000000 61")),
    one(0x03, bytes("40000000 00")),
    one(0x07, "short"),
    one(0x0B, "abc"),
    one(0x06, ""), one(0x0C, ""), one(0x0E, ""), one(0x0F, ""), one(0x20, ""),
    bytes("0f000000 10 6100 01000000 10 6100 00"),
    bytes("13000000 10 6100 01000000 10 6100 02000000 00"),
  }
  for index, wire in ipairs(refused) do
    local ok, raised = pcall(bson.decode, wire)
    self:assert_false(ok, "input " .. index)
    self:assert_true(core.is_instance_of(raised, core.ProtocolError), "input " .. index .. ": " .. tostring(raised))
  end
end

function T:test_a_negative_binary_length_is_refused_as_such()
  local ok, raised = pcall(bson.decode, one(0x05, string.pack("<i4", -1) .. "\0"))
  self:assert_false(ok)
  self:assert_true(raised.message:find("binary of invalid length", 1, true) ~= nil, raised.message)
end

local function nested(levels)
  local document = {}
  for _ = 2, levels do document = { a = document } end
  return document
end

function T:test_nesting_is_bounded_in_both_directions()
  local wire = bson.encode(nested(100))
  assert_same_bytes(self, wire)
  self:assert_error(function() bson.encode(nested(101)) end, { class = core.ArgumentError })
  local body = "\x03a\0" .. wire
  self:assert_error(function() bson.decode(string.pack("<i4", #body + 5) .. body .. "\0") end,
    { class = core.ProtocolError })
end

-- Any input, however damaged, either decodes or raises a ProtocolError: no other error escapes.
function T:test_damaged_input_raises_only_protocol_errors()
  local wire = bson.encode(bson.document("s", "text", "d", { n = 1, l = { 1.5, true } }, "b", bson.Binary("abc", 2),
    "r", bson.Regex("a", "i"), "i", bson.ObjectId()))
  math.randomseed(7)
  for _ = 1, 3000 do
    local position = math.random(#wire)
    local damaged = wire:sub(1, position - 1) .. string.char(math.random(0, 255)) .. wire:sub(position + 1)
    local ok, raised = pcall(bson.decode, damaged)
    if not ok then self:assert_true(core.is_instance_of(raised, core.ProtocolError), tostring(raised)) end
  end
  math.randomseed()
end

return T
