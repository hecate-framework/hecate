local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local T = test.Case("SqlTypesTest")

function T:test_decimal_keeps_text_and_rejects_floats()
  self:assert_equal("-12.50", tostring(sql.Decimal("-12.50")))
  self:assert_equal("7", tostring(sql.Decimal(7)))
  self:assert_true(core.is_instance_of(self:assert_error(function() sql.Decimal(1.5) end), core.ArgumentError))
  self:assert_true(core.is_instance_of(self:assert_error(function() sql.Decimal("1.") end), core.ArgumentError))
end

function T:test_decimals_of_the_same_value_are_equal_and_keep_their_text()
  for _, pair in ipairs({ { "1.5", "1.50" }, { "7", "7.00" }, { "007.5", "7.5" }, { "-0", "0.0" }, { "-01.20", "-1.2" } }) do
    self:assert_true(sql.Decimal(pair[1]) == sql.Decimal(pair[2]), pair[1] .. " = " .. pair[2])
    self:assert_equal(pair[1], tostring(sql.Decimal(pair[1])))
  end
  for _, pair in ipairs({ { "1.5", "1.05" }, { "10", "1" }, { "-1.5", "1.5" }, { "100", "1.00" }, { "0.1", "1" } }) do
    self:assert_false(sql.Decimal(pair[1]) == sql.Decimal(pair[2]), pair[1] .. " ~= " .. pair[2])
  end
end

function T:test_date_validates_calendar()
  self:assert_equal("2024-02-29", tostring(sql.Date(2024, 2, 29)))
  self:assert_true(core.is_instance_of(self:assert_error(function() sql.Date(2023, 2, 29) end), core.ArgumentError))
  self:assert_equal(sql.Date(2020, 1, 2), sql.Date.parse("2020-01-02"))
end

function T:test_timestamp_round_trip_with_offset()
  local ts = sql.Timestamp.parse("2026-12-15T12:40:05+02:30")
  self:assert_equal(150, ts.offset)
  self:assert_equal("2026-12-15 12:40:05+02:30", tostring(ts))
  self:assert_equal("2026-12-15 00:00:00Z", tostring(sql.Timestamp.parse("2026-12-15 00:00:00Z")))
  self:assert_true(core.is_instance_of(self:assert_error(function() sql.Timestamp.parse("nope") end), core.ArgumentError))
end

function T:test_uuid_is_lowercased_and_validated()
  local u = sql.Uuid("123E4567-E89B-12D3-A456-426614174000")
  self:assert_equal("123e4567-e89b-12d3-a456-426614174000", tostring(u))
  self:assert_true(core.is_instance_of(self:assert_error(function() sql.Uuid("x") end), core.ArgumentError))
end

function T:test_type_map_decodes_encodes_and_passes_null_through()
  local map = sql.TypeMap()
  map:register("numeric", function(raw) return sql.Decimal(raw) end):register_encoder(sql.Decimal, tostring)
  self:assert_equal("3.10", tostring(map:decode("numeric", "3.10")))
  self:assert_true(map:decode("numeric", sql.NULL) == sql.NULL)
  self:assert_equal("raw", map:decode("unknown", "raw"))
  self:assert_equal("3.10", map:encode(sql.Decimal("3.10")))
  self:assert_equal(5, map:encode(5))
end

function T:test_an_error_does_not_echo_the_refused_value()
  for _, refused in ipairs({
    function() sql.Decimal("12x-private") end, function() sql.Date.parse("private") end,
    function() sql.Date(1987, 2, 31) end, function() sql.Timestamp.parse("private") end,
    function() sql.Timestamp.parse("1987-02-03 10:00:00private") end, function() sql.Uuid("private") end,
  }) do
    local err = self:assert_error(refused)
    self:assert_equal(nil, err.message:find("private", 1, true), err.message)
    self:assert_equal(nil, err.message:find("1987", 1, true), err.message)
  end
end

function T:test_the_text_null_is_a_value_and_is_decoded()
  local map = sql.TypeMap():register("word", function(raw) return { raw } end)
  self:assert_equal({ "NULL" }, map:decode("word", "NULL"))
end

return T
