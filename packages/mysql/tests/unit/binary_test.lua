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

return T
