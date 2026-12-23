-- The binary protocol: the encoding of parameters.
local test = require("hecate.test")
local sql = require("hecate.sql")
local binary = require("hecate.mysql.binary")
local T = test.Case("MysqlBinaryTest")

function T:test_a_timestamp_whose_fraction_rounds_up_never_encodes_a_million_microseconds()
  local date = sql.Date(2024, 2, 29)
  local payload = binary.execute(1, { sql.Timestamp(date, 13, 45, 59.9999996, 0) })
  -- the value starts after: command, id, flags, iteration count, bitmap, new-params flag, 2 type bytes; then length 11.
  local body = payload:sub(1 + 4 + 1 + 4 + 1 + 1 + 2 + 1)
  local micro = string.unpack("<I4", body, 9)
  self:assert_true(micro <= 999999)
  self:assert_equal(59, body:byte(8))
end

local function defs(...)
  local out = {}
  for i, spec in ipairs({ ... }) do
    out[i] = { name = "c", table = "t", charset = 63, length = 20, decimals = 0, type = spec[1], flags = spec[2] or 0 }
  end
  return out
end

local function row(...) return "\0\0" .. table.concat({ ... }) end

function T:test_an_unsigned_bigint_above_the_signed_range_is_a_decimal()
  local decoded = binary.parse_row(row(string.pack("<i8", -1)), defs({ 8, 32 }))
  self:assert_equal("18446744073709551615", tostring(decoded[1]))
end

function T:test_year_is_an_integer()
  self:assert_equal(2024, binary.parse_row(row(string.pack("<I2", 2024)), defs({ 13, 32 }))[1])
end

function T:test_time_keeps_its_sign_hours_over_a_day_and_microseconds()
  local negative = string.pack("<BBI4BBB", 8, 1, 1, 2, 3, 4)
  self:assert_equal("-26:03:04", binary.parse_row(row(negative), defs({ 11 }))[1])
  local fraction = string.pack("<BBI4BBBI4", 12, 0, 0, 1, 2, 3, 500)
  self:assert_equal("01:02:03000500", binary.parse_row(row(fraction), defs({ 11 }))[1])
  self:assert_equal("00:00:00", binary.parse_row(row("\0"), defs({ 11 }))[1])
end

function T:test_a_zero_date_stays_text()
  self:assert_equal("0000-00-00", binary.parse_row(row("\0"), defs({ 10 }))[1])
  local zero = string.pack("<BI2BB", 4, 0, 0, 0)
  self:assert_equal("0000-00-00", binary.parse_row(row(zero), defs({ 10 }))[1])
  local datetime = string.pack("<BI2BBBBB", 7, 0, 0, 0, 1, 2, 3)
  self:assert_equal("0000-00-00 01:02:03", binary.parse_row(row(datetime), defs({ 12 }))[1])
end

function T:test_a_truncated_or_overlong_row_is_refused()
  local ok = pcall(binary.parse_row, row(string.pack("<i4", 1)):sub(1, -2), defs({ 3 }))
  self:assert_false(ok)
  ok = pcall(binary.parse_row, row(string.pack("<i4", 1), "x"), defs({ 3 }))
  self:assert_false(ok)
end

return T
