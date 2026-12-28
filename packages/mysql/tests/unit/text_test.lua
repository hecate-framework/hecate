-- The text protocol and the commands of a session, with the server played on a scripted in-memory stream.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local Connection = require("hecate.mysql.connection")
local messages = require("hecate.mysql.messages")
local crypto = require("hecate.mysql.crypto")
local support = require("hecate.mysql.testing")
local T = test.Case("MysqlTextProtocolTest")

function T:set_up() support.fake_sha256() end
function T:tear_down() crypto.set_provider(nil) end

local function open(handler, extra)
  local stream = support.session(handler, extra)
  return Connection.establish(stream, { user = "bob", host = "db" }), stream
end

local function commands(stream)
  local out = {}
  for _, p in ipairs(support.packets(stream:written())) do out[#out + 1] = p end
  table.remove(out, 1) -- the login response
  return out
end

function T:test_a_query_is_sent_as_com_query_with_sequence_zero_and_the_text_untouched()
  local connection, stream = open(function() return support.ok_with(0) end)
  connection:execute("SELECT 'a;b' -- ?")
  local sent = commands(stream)
  self:assert_equal(1, #sent)
  self:assert_equal(0, sent[1].sequence)
  self:assert_equal("\3SELECT 'a;b' -- ?", sent[1].payload)
end

function T:test_a_result_set_is_decoded_by_column_type_with_null_and_many_rows()
  local columns = { { "id", 3 }, { "name", 253 }, { "price", 246 }, { "ratio", 5 }, { "big", 8 } }
  local rows = {}
  for i = 1, 300 do rows[i] = { tostring(i), "n" .. i, "1.50", "0.25", "18446744073709551615" } end
  rows[2] = { "2", false, false, false, "-5" }
  local connection = open(function() return support.result_set(columns, rows) end, { chunk_size = 7 })
  local result = connection:query("SELECT * FROM t")
  self:assert_equal(300, result:count())
  self:assert_equal("id", result:columns()[1].name)
  self:assert_equal("int", result:columns()[1].type)
  self:assert_equal("decimal", result:columns()[3].type)
  local first = result:first()
  self:assert_equal(1, first.id)
  self:assert_equal("n1", first.name)
  self:assert_equal("1.50", first.price.text)
  self:assert_equal(0.25, first.ratio)
  self:assert_equal("18446744073709551615", first.big.text)
  local second
  for tuple in result:rows() do if tuple.id == 2 then second = tuple end end
  self:assert_equal(sql.NULL, second.name)
  self:assert_equal(sql.NULL, second.price)
  self:assert_equal(-5, second.big)
  local last
  for tuple in result:rows() do last = tuple end
  self:assert_equal(300, last.id)
end

function T:test_an_ok_reports_affected_rows_and_the_last_insert_id()
  local connection = open(function() return support.ok_with(3, 41) end)
  local result = connection:execute("INSERT INTO t VALUES (1)")
  self:assert_equal(3, result:affected())
  self:assert_equal(41, result:last_insert_id())
  self:assert_equal(0, result:count())
end

function T:test_a_server_error_is_mapped_and_the_connection_stays_usable()
  local calls = 0
  local connection = open(function()
    calls = calls + 1
    if calls == 1 then return support.err(1062, "23000", "Duplicate entry 'x' for key 'u'") end
    return support.ok_with(0)
  end)
  local ok, err = pcall(connection.execute, connection, "INSERT")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.IntegrityViolationError))
  self:assert_equal("unique", err.context.kind)
  self:assert_nil(err.message:find("'x'", 1, true))
  self:assert_false(connection:is_closed())
  connection:execute("SELECT 1")
  self:assert_equal(2, calls)
end

function T:test_an_error_in_the_middle_of_rows_is_raised_and_the_connection_stays_usable()
  local calls = 0
  local connection = open(function()
    calls = calls + 1
    if calls > 1 then return support.ok_with(0) end
    local packets = support.result_set({ { "a", 3 } }, { { "1" } })
    packets[#packets] = support.err(1317, "70100", "Query execution was interrupted")
    return packets
  end)
  self:assert_false(pcall(connection.query, connection, "SELECT 1"))
  self:assert_false(connection:is_closed())
  connection:query("SELECT 2")
end

function T:test_further_results_of_a_call_are_read_so_the_connection_stays_in_step()
  local calls = 0
  local connection, stream = open(function()
    calls = calls + 1
    if calls > 1 then return support.ok_with(0) end
    local first = support.result_set({ { "a", 3 } }, { { "1" } }, messages.STATUS.MORE_RESULTS_EXISTS | 2)
    first[#first + 1] = support.ok_with(0, 0, 2)
    return first
  end)
  local result = connection:query("CALL p()")
  self:assert_equal(1, result:first().a)
  connection:query("SELECT 2")
  self:assert_equal(2, #commands(stream))
end

function T:test_a_broken_stream_closes_the_connection()
  local connection = open(function() return "\255" end) -- an ERR packet cut short
  local ok, err = pcall(connection.query, connection, "SELECT 1")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ProtocolError))
  self:assert_true(connection:is_closed())
  local again, state = pcall(connection.query, connection, "SELECT 1")
  self:assert_false(again)
  self:assert_true(core.is_instance_of(state, core.StateError))
end

function T:test_a_local_infile_request_is_refused()
  local connection = open(function() return "\251/etc/passwd" end)
  local ok, err = pcall(connection.query, connection, "LOAD DATA LOCAL INFILE 'x' INTO TABLE t")
  self:assert_false(ok)
  self:assert_equal("local_infile_refused", err.context.reason)
  self:assert_true(connection:is_closed())
end

function T:test_parameters_are_never_interpolated()
  local connection, stream = open(function(command)
    if command:byte(1) == 0x16 then return support.prepare_ok(1, 1) end
    if command:byte(1) == 0x19 then return nil end
    return support.ok_with(0)
  end)
  connection:execute("SELECT ?", { "x'; DROP TABLE t; --" })
  local sent = commands(stream)
  self:assert_equal(3, #sent)
  self:assert_equal("\22SELECT ?", sent[1].payload)
  self:assert_equal(0x17, sent[2].payload:byte(1))
  self:assert_true(sent[2].payload:find("x'; DROP TABLE t; --", 1, true) ~= nil)
  self:assert_equal(0x19, sent[3].payload:byte(1))
  connection:execute("SELECT 1", {})
  self:assert_equal(4, #commands(stream))
end

function T:test_a_transaction_commits_and_rolls_back_and_nests_with_savepoints()
  local connection, stream = open(function() return support.ok_with(0) end)
  self:assert_equal(5, connection:transaction(function() return 5 end))
  self:assert_false(pcall(connection.transaction, connection, function() error("boom", 0) end))
  connection:transaction(function()
    self:assert_false(pcall(connection.transaction, connection, function() error("inner", 0) end))
  end)
  local texts = {}
  for _, sent in ipairs(commands(stream)) do texts[#texts + 1] = sent.payload:sub(2) end
  self:assert_equal("BEGIN,COMMIT,BEGIN,ROLLBACK,BEGIN,SAVEPOINT hecate_sp_4,ROLLBACK TO SAVEPOINT hecate_sp_4,"
    .. "RELEASE SAVEPOINT hecate_sp_4,COMMIT", table.concat(texts, ","))
end

function T:test_isolation_and_read_only_use_set_transaction_before_the_begin()
  local connection, stream = open(function() return support.ok_with(0) end)
  connection:transaction(function() end, { isolation = "serializable", read_only = true })
  local texts = {}
  for _, sent in ipairs(commands(stream)) do texts[#texts + 1] = sent.payload:sub(2) end
  self:assert_equal("SET TRANSACTION ISOLATION LEVEL SERIALIZABLE, READ ONLY,BEGIN,COMMIT", table.concat(texts, ","))
  local ok, err = pcall(connection.transaction, connection, function() end, { isolation = "chaotic" })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
end

function T:test_ping_reset_and_close_use_their_commands()
  local connection, stream = open(function(command)
    if command == "\255" then return support.err(1, "HY000", "x") end
    return support.ok()
  end)
  self:assert_true(connection:ping())
  connection:reset()
  connection:quit()
  local sent = commands(stream)
  self:assert_equal("\14", sent[1].payload)
  self:assert_equal("\31", sent[2].payload)
  self:assert_equal("\1", sent[3].payload)
  self:assert_false(connection:ping())
end

function T:test_a_ping_on_a_dead_connection_gives_false_and_closes_it()
  local connection = open(function() return nil end)
  self:assert_false(connection:ping())
  self:assert_true(connection:is_closed())
end

function T:test_reset_rolls_back_a_transaction_left_open()
  local connection, stream = open(function() return support.ok() end)
  local finish = require("hecate.sql.transaction").open(connection)
  connection:reset()
  local texts = {}
  for _, sent in ipairs(commands(stream)) do texts[#texts + 1] = sent.payload:sub(1, 1) == "\3" and sent.payload:sub(2) or "cmd" end
  self:assert_equal("BEGIN,ROLLBACK,cmd", table.concat(texts, ","))
  self:assert_not_nil(finish)
end

function T:test_the_descriptor_follows_the_server()
  local mysql = open(function() return support.ok() end, { version = "8.0.36" })
  local d = mysql:descriptor()
  self:assert_equal("mysql", d.dialect)
  self:assert_equal("8.0.36", d.version)
  self:assert_false(d.capabilities.returning)
  local maria = open(function() return support.ok() end, { version = "5.5.5-10.11.6-MariaDB" })
  d = maria:descriptor()
  self:assert_equal("mariadb", d.dialect)
  self:assert_true(d.capabilities.returning)
  local old = open(function() return support.ok() end, { version = "5.5.5-10.4.32-MariaDB" })
  self:assert_false(old:descriptor().capabilities.returning)
end

function T:test_binary_values_round_trip()
  local binary = require("hecate.mysql.binary")
  local payload = binary.execute(7, { 5, "x", sql.NULL, true, 1.5, sql.Date(2020, 2, 29) })
  self:assert_equal(0x17, payload:byte(1))
  local row = "\0\0" .. string.pack("<i8", 42) .. string.pack("<BI2BB", 4, 2024, 5, 6) .. "\3abc"
  local definitions = {}
  for i, code in ipairs({ 8, 10, 253 }) do
    definitions[i] = { name = "c", table = "t", charset = 63, length = 20, decimals = 0, type = code, flags = 0 }
  end
  local decoded = binary.parse_row(row, definitions)
  self:assert_equal(42, decoded[1])
  self:assert_equal("2024-05-06", tostring(decoded[2]))
  self:assert_equal("abc", decoded[3])
  local defs3 = {}
  for i = 1, 3 do defs3[i] = { name = "c", table = "t", charset = 63, length = 20, decimals = 0, type = 8, flags = 0 } end
  local with_null = binary.parse_row("\0" .. string.char(1 << 3) .. string.pack("<i8i8", 1, 3), defs3)
  self:assert_equal(sql.NULL, with_null[2])
end

function T:test_prepared_statement_is_reusable_and_close_is_idempotent()
  local connection = open(function(command)
    if command:byte(1) == 0x16 then return support.prepare_ok(3, 1) end
    if command:byte(1) == 0x17 then return support.ok_with(1) end
    return nil
  end)
  local statement = connection:prepare("UPDATE t SET a = ? WHERE 1")
  self:assert_equal(1, statement:execute({ 5 }):affected())
  self:assert_equal(1, statement:execute({ 6 }):affected())
  local ok, err = pcall(statement.execute, statement, {})
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  statement:close()
  statement:close()
  ok, err = pcall(statement.execute, statement, { 1 })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.StateError))
end

function T:test_text_dates_are_decoded_like_binary_rows_and_a_zero_date_stays_text()
  local text = require("hecate.mysql.text")
  local date = text.decode_value("2026-12-21", 10)
  self:assert_true(core.is_instance_of(date, sql.Date))
  self:assert_equal(12, date.month)
  local stamp = text.decode_value("2026-12-21 06:40:05", 12)
  self:assert_true(core.is_instance_of(stamp, sql.Timestamp))
  self:assert_equal(5, stamp.second)
  stamp = text.decode_value("2026-12-21 06:40:05.250000", 7)
  self:assert_equal(5.25, stamp.second)
  self:assert_equal("0000-00-00", text.decode_value("0000-00-00", 10))
  self:assert_equal("0000-00-00 00:00:00", text.decode_value("0000-00-00 00:00:00", 12))
  self:assert_equal("-12:30:00", text.decode_value("-12:30:00", 11))
end

function T:test_json_and_blob_columns_stay_strings()
  local text = require("hecate.mysql.text")
  self:assert_equal('{"a":1}', text.decode_value('{"a":1}', 245)) -- JSON
  self:assert_equal("\0\1\255", text.decode_value("\0\1\255", 252)) -- BLOB
  -- the server writes a whole DOUBLE without a fraction: it is still a float
  self:assert_equal("float", math.type(text.decode_value("1", 5)))
end

return T
