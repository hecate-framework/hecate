---@diagnostic disable: undefined-field
-- The type mapping between PostgreSQL types and Lua values.
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local codecs = require("hecate.postgresql.codecs")
local T = test.Case("PostgresqlCodecsTest")

function T:test_binary_scalars_decode_to_lua_values()
  self:assert_equal(-5, codecs.decode(23, 1, string.pack(">i4", -5)))
  self:assert_equal(math.mininteger, codecs.decode(20, 1, string.pack(">i8", math.mininteger)))
  self:assert_equal(7, codecs.decode(21, 1, string.pack(">i2", 7)))
  self:assert_equal(4294967295, codecs.decode(26, 1, string.pack(">I4", 4294967295)))
  self:assert_equal(2.5, codecs.decode(701, 1, string.pack(">d", 2.5)))
  self:assert_equal(0.5, codecs.decode(700, 1, string.pack(">f", 0.5)))
  self:assert_true(codecs.decode(16, 1, "\1"))
  self:assert_false(codecs.decode(16, 1, "\0"))
  self:assert_equal("\0\1\255", codecs.decode(17, 1, "\0\1\255"))
  local uuid = codecs.decode(2950, 1, "\18\52\86\120\18\52\86\120\18\52\86\120\18\52\86\120")
  self:assert_equal("12345678-1234-5678-1234-567812345678", tostring(uuid))
  self:assert_true(core.is_instance_of(uuid, sql.Uuid))
end

function T:test_a_binary_value_of_the_wrong_size_is_a_protocol_error()
  self:assert_error(function() codecs.decode(23, 1, "\0\0") end, { class = core.ProtocolError })
  self:assert_error(function() codecs.decode(2950, 1, "short") end, { class = core.ProtocolError })
end

function T:test_text_scalars_decode_to_lua_values()
  self:assert_equal(42, codecs.decode(23, 0, "42"))
  self:assert_equal(-9223372036854775807 - 1, codecs.decode(20, 0, "-9223372036854775808"))
  self:assert_equal(1.5, codecs.decode(701, 0, "1.5"))
  self:assert_equal(math.huge, codecs.decode(701, 0, "Infinity"))
  self:assert_equal(-math.huge, codecs.decode(701, 0, "-Infinity"))
  local nan = codecs.decode(701, 0, "NaN")
  self:assert_true(nan ~= nan)
  self:assert_true(codecs.decode(16, 0, "t"))
  self:assert_false(codecs.decode(16, 0, "f"))
  self:assert_equal("\222\173", codecs.decode(17, 0, "\\xdead"))
  self:assert_equal("a\\b\1", codecs.decode(17, 0, "a\\\\b\\001"))
end

function T:test_numeric_is_a_decimal_never_a_float()
  local value = codecs.decode(1700, 0, "-12.50")
  self:assert_true(core.is_instance_of(value, sql.Decimal))
  self:assert_equal("-12.50", value.text)
  self:assert_equal("NaN", codecs.decode(1700, 0, "NaN"))
  self:assert_equal("Infinity", codecs.decode(1700, 0, "Infinity"))
end

function T:test_dates_and_timestamps_are_value_classes_or_their_text()
  local date = codecs.decode(1082, 0, "2024-02-29")
  self:assert_true(core.is_instance_of(date, sql.Date))
  self:assert_equal(29, date.day)
  self:assert_equal("infinity", codecs.decode(1082, 0, "infinity"))
  self:assert_equal("0044-03-15 BC", codecs.decode(1082, 0, "0044-03-15 BC"))
  local ts = codecs.decode(1184, 0, "2024-02-29 13:14:15.25+05:30")
  self:assert_true(core.is_instance_of(ts, sql.Timestamp))
  self:assert_equal(330, ts.offset)
  self:assert_equal(15.25, ts.second)
  self:assert_equal(60, codecs.decode(1184, 0, "2024-02-29 13:14:15+01").offset)
  self:assert_equal(0, codecs.decode(1114, 0, "2024-02-29 13:14:15").offset)
  self:assert_equal("-infinity", codecs.decode(1184, 0, "-infinity"))
end

function T:test_json_and_unknown_types_are_text()
  self:assert_equal('{"a":1}', codecs.decode(3802, 0, '{"a":1}'))
  self:assert_equal('[1]', codecs.decode(114, 0, '[1]'))
  self:assert_equal("(1,2)", codecs.decode(600, 0, "(1,2)"))
  self:assert_equal("1 day", codecs.decode(1186, 0, "1 day"))
end

function T:test_null_is_the_sentinel()
  self:assert_true(codecs.decode(23, 1, false) == sql.NULL)
  self:assert_true(codecs.decode(999999, 0, false) == sql.NULL)
end

function T:test_arrays_decode_to_nested_lists_with_null_and_quoting()
  local list = codecs.decode(1007, 0, "{1,2,NULL,4}")
  self:assert_equal(4, #list)
  self:assert_true(list[3] == sql.NULL)
  self:assert_equal(4, list[4])
  local text = codecs.decode(1009, 0, '{a,"b,c","d \\"e\\"","NULL",""}')
  self:assert_equal("b,c", text[2])
  self:assert_equal('d "e"', text[3])
  self:assert_equal("NULL", text[4])
  self:assert_equal("", text[5])
  local nested = codecs.decode(1007, 0, "{{1,2},{3,4}}")
  self:assert_equal(4, nested[2][2])
  self:assert_equal(0, #codecs.decode(1007, 0, "{}"))
  self:assert_equal(2, codecs.decode(1007, 0, "[0:1]={5,6}")[2] - 4)
  self:assert_equal("2024-01-01", tostring(codecs.decode(1182, 0, "{2024-01-01}")[1]))
  self:assert_equal("1.5", codecs.decode(1231, 0, "{1.5}")[1].text)
end

function T:test_a_malformed_array_is_a_protocol_error()
  for _, text in ipairs({ "{1,2", "1,2}", "{1,,2}", '{"a}', "{1}x", "[0:1" }) do
    self:assert_error(function() codecs.decode(1007, 0, text) end, { class = core.ProtocolError })
  end
end

function T:test_the_result_format_is_binary_only_where_a_binary_decoder_exists()
  self:assert_equal(1, codecs.result_format(23))
  self:assert_equal(1, codecs.result_format(2950))
  self:assert_equal(1, codecs.result_format(17))
  self:assert_equal(0, codecs.result_format(1700))
  self:assert_equal(0, codecs.result_format(1184))
  self:assert_equal(0, codecs.result_format(1007))
  self:assert_equal(0, codecs.result_format(424242))
end

function T:test_type_names()
  self:assert_equal("integer", codecs.type_name(23))
  self:assert_equal("integer[]", codecs.type_name(1007))
  self:assert_equal("oid:424242", codecs.type_name(424242))
end

function T:test_parameters_are_encoded_for_the_inferred_type()
  local bytes, format = codecs.encode(5, 23)
  self:assert_equal(string.pack(">i4", 5), bytes)
  self:assert_equal(1, format)
  self:assert_equal(string.pack(">i8", -1), (codecs.encode(-1, 20)))
  self:assert_equal(string.pack(">d", 5.0), (codecs.encode(5, 701)))
  self:assert_equal(string.pack(">f", 0.5), (codecs.encode(0.5, 700)))
  self:assert_equal(string.pack(">i2", 3), (codecs.encode(3.0, 21)))
  self:assert_equal("\1", (codecs.encode(true, 16)))
  self:assert_equal("t", (codecs.encode(true, 25)))
  self:assert_equal("\0\255", (codecs.encode("\0\255", 17)))
  local text, text_format = codecs.encode("hello", 25)
  self:assert_equal("hello", text)
  self:assert_equal(0, text_format)
  self:assert_equal("12", (codecs.encode(12, 25)))
  self:assert_equal("0.10000000000000001", (codecs.encode(0.1, 1700)))
  self:assert_equal("NaN", (codecs.encode(0 / 0, 1700)))
  self:assert_equal("-12.50", (codecs.encode(sql.Decimal("-12.50"), 1700)))
  self:assert_equal("2024-02-29", (codecs.encode(sql.Date(2024, 2, 29), 1082)))
  self:assert_equal("12345678-1234-5678-1234-567812345678", (codecs.encode(sql.Uuid("12345678-1234-5678-1234-567812345678"), 2950)))
  self:assert_equal(false, (codecs.encode(sql.NULL, 25)))
end

function T:test_parameters_that_do_not_fit_are_refused()
  self:assert_error(function() codecs.encode(40000, 21) end, { class = core.ArgumentError })
  self:assert_error(function() codecs.encode(2 ^ 31, 23) end, { class = core.ArgumentError })
  self:assert_error(function() codecs.encode(1.5, 23) end, { class = core.ArgumentError })
  self:assert_error(function() codecs.encode(-1, 26) end, { class = core.ArgumentError })
  self:assert_error(function() codecs.encode(print, 25) end, { class = core.ArgumentError })
  self:assert_error(function() codecs.encode({ print }, 1009) end, { class = core.ArgumentError })
end

function T:test_arrays_are_encoded_as_text_literals_with_quoting()
  self:assert_equal('{1,2,NULL}', (codecs.encode({ 1, 2, sql.NULL }, 1007)))
  self:assert_equal('{"a,b","say \\"hi\\"","back\\\\slash"}', (codecs.encode({ "a,b", 'say "hi"', "back\\slash" }, 1009)))
  self:assert_equal('{{1,2},{3,4}}', (codecs.encode({ { 1, 2 }, { 3, 4 } }, 1007)))
  self:assert_equal('{t,f}', (codecs.encode({ true, false }, 1000)))
  self:assert_equal('{1.5}', (codecs.encode({ 1.5 }, 1022)))
  self:assert_equal('{"2024-01-01"}', (codecs.encode({ sql.Date(2024, 1, 1) }, 1182)))
  self:assert_equal("{}", (codecs.encode({}, 1007)))
end

function T:test_the_row_decoder_refuses_json_in_the_binary_format_as_decode_does()
  for _, oid in ipairs({ 114, 3802 }) do
    self:assert_false(pcall(codecs.decoder(oid, 1), "\1{}", 1, 3), tostring(oid))
    self:assert_equal("{}", codecs.decoder(oid, 0)("{}", 1, 2), tostring(oid))
  end
end

return core.finalise(T)
