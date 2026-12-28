---@diagnostic disable: undefined-field, invisible  -- the errors of `pcall` are classes with `code` and `context`
-- The query protocols on a connection, with the server played on a scripted stream.
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local Connection = require("hecate.postgresql.connection")
local backend = require("hecate.postgresql.backend")
local messages = require("hecate.postgresql.messages")
local ScriptedStream = require("hecate.postgresql.scripted")
local T = test.Case("PostgresqlQueryTest")

local INT4, TEXT = 23, 25

local function open(extra)
  local stream = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("server_version", "16.2"),
    backend.parameter_status("client_encoding", "UTF8"), backend.backend_key_data(7, "\1\2\3\4"), backend.ready("I") } })
  local options = { user = "bob", password = "x", host = "h", port = 5432 }
  for k, v in pairs(extra or {}) do options[k] = v end
  local connection = Connection.establish(stream, options)
  local mark = #stream.writes
  return connection, stream, mark
end

local function since(stream, mark) return table.concat(stream.writes, "", mark + 1) end

function T:test_a_simple_query_decodes_text_values_and_null()
  local c, stream = open()
  stream:push(backend.row_description({ { "n", INT4 }, { "t", TEXT }, { "z", TEXT } }) .. backend.data_row({ "42", "hi", false })
    .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  local rs = c:query("SELECT 42 AS n, 'hi' AS t, NULL AS z")
  self:assert_equal(1, rs:count())
  self:assert_equal(42, rs:first().n)
  self:assert_equal("hi", rs:first()[2])
  self:assert_true(rs:first().z == sql.NULL)
  self:assert_equal("integer", rs:columns()[1].type)
  self:assert_equal(0, rs:affected())
  self:assert_equal(messages.query("SELECT 42 AS n, 'hi' AS t, NULL AS z"), stream.writes[#stream.writes])
end

function T:test_max_rows_bounds_the_rows_one_call_receives_and_fails_the_connection()
  local c, stream = open({ max_rows = 2 })
  stream:push(backend.row_description({ { "a", INT4 } }) .. backend.data_row({ "1" }) .. backend.data_row({ "2" })
    .. backend.command_complete("SELECT 2") .. backend.ready("I"))
  self:assert_equal(2, c:query("SELECT a"):count())
  stream:push(backend.row_description({ { "a", INT4 } }) .. backend.data_row({ "1" }) .. backend.data_row({ "2" })
    .. backend.data_row({ "3" }) .. backend.command_complete("SELECT 3") .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "SELECT a")
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
  self:assert_equal("max_rows", err.context.reason)
end

function T:test_command_tags_give_the_affected_count()
  local c, stream = open()
  for tag, expected in pairs({ ["INSERT 0 3"] = 3, ["UPDATE 2"] = 2, ["DELETE 0"] = 0, ["MERGE 5"] = 5, ["CREATE TABLE"] = 0 }) do
    stream:push(backend.command_complete(tag) .. backend.ready("I"))
    self:assert_equal(expected, c:execute("x"):affected(), tag)
  end
end

function T:test_several_statements_answer_with_the_last_and_an_empty_query_with_nothing()
  local c, stream = open()
  stream:push(backend.command_complete("BEGIN") .. backend.row_description({ { "a", INT4 } }) .. backend.data_row({ "1" })
    .. backend.command_complete("SELECT 1") .. backend.ready("T"))
  self:assert_equal(1, c:query("BEGIN; SELECT 1"):scalar())
  self:assert_equal("transaction", c:transaction_status())
  stream:push(backend.empty_query() .. backend.ready("I"))
  self:assert_equal(0, c:query(""):count())
end

function T:test_a_server_error_is_raised_and_the_connection_stays_usable()
  local c, stream = open()
  stream:push(backend.error_response({ sqlstate = "42601", message = 'syntax error at or near "SELEC"' }) .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "SELEC 1")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.SyntaxError))
  self:assert_false(c:is_closed())
  stream:push(backend.command_complete("SELECT") .. backend.ready("I"))
  c:query("SELECT 1")
end

function T:test_a_failed_transaction_status_is_tracked()
  local c, stream = open()
  stream:push(backend.error_response({ sqlstate = "23505", message = "duplicate key" }) .. backend.ready("E"))
  pcall(c.query, c, "INSERT")
  self:assert_equal("failed", c:transaction_status())
end

function T:test_a_fatal_error_closes_the_connection()
  local c, stream = open()
  stream:push(backend.error_response({ severity = "FATAL", severity_nonlocalized = "FATAL", sqlstate = "57P01",
    message = "terminating connection due to administrator command" }) .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_false(ok)
  self:assert_true(c:is_closed())
  self:assert_true(stream.closed)
  local ok2, err2 = pcall(c.query, c, "SELECT 1")
  self:assert_false(ok2)
  self:assert_true(core.is_instance_of(err2, core.StateError))
  self:assert_equal("57P01", err.context.sqlstate)
end

function T:test_a_stream_that_ends_in_the_middle_of_a_reply_closes_the_connection()
  local c, stream = open()
  stream:push(backend.row_description({ { "a", INT4 } }):sub(1, 6))
  local ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.NetworkError))
  self:assert_true(c:is_closed())
end

function T:test_an_unexpected_message_is_a_protocol_violation_and_closes()
  local c, stream = open()
  stream:push(backend.data_row({ "1" }))
  local ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
  self:assert_true(c:is_closed())
end

function T:test_a_row_that_does_not_match_its_description_is_a_violation()
  local c, stream = open()
  stream:push(backend.row_description({ { "a", INT4 } }) .. backend.data_row({ "1", "2" }) .. backend.command_complete("SELECT 1")
    .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
end

function T:test_rows_split_across_reads_decode_as_whole_ones()
  local long = ("x"):rep(200000)
  for _, size in ipairs({ 1, 3, 7, 4096 }) do
    local c, stream = open()
    stream._chunk = size
    local value = size < 7 and "short" or long
    stream:push(backend.row_description({ { "n", INT4 }, { "t", TEXT }, { "z", TEXT } }) .. backend.data_row({ "1", value, false })
      .. backend.data_row({ "2", "", "b" }) .. backend.command_complete("SELECT 2") .. backend.ready("I"))
    local rs = c:query("SELECT 1")
    self:assert_equal(2, rs:count(), tostring(size))
    self:assert_equal(value, rs:first().t, tostring(size))
    self:assert_true(rs:first().z == sql.NULL, tostring(size))
    local rows = rs:rows()
    rows()
    local second = rows()
    self:assert_equal(2, second.n, tostring(size))
    self:assert_equal("", second.t, tostring(size))
    self:assert_equal("b", second.z, tostring(size))
  end
end

function T:test_a_malformed_data_row_is_a_violation()
  local function raw(body) return string.pack(">c1I4", "D", #body + 4) .. body end
  local cases = {
    short = raw(string.pack(">I2i4", 1, 9) .. "12"),
    trailing = raw(string.pack(">I2i4", 1, 1) .. "1zz"),
    negative = raw(string.pack(">I2i4", 1, -2)),
    length = string.pack(">c1I4", "D", 3),
  }
  for name, bytes in pairs(cases) do
    local c, stream = open()
    stream:push(backend.row_description({ { "a", INT4 } }) .. bytes .. backend.command_complete("SELECT 1") .. backend.ready("I"))
    local ok, err = pcall(c.query, c, "SELECT 1")
    self:assert_false(ok, name)
    self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code, name)
    self:assert_true(c:is_closed(), name)
  end
end

function T:test_a_stream_that_ends_inside_a_data_row_closes_the_connection()
  local c, stream = open()
  stream:push(backend.row_description({ { "a", TEXT } }) .. backend.data_row({ "hello" }):sub(1, 9))
  local ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.NetworkError))
  self:assert_true(c:is_closed())
end

function T:test_a_value_that_cannot_be_decoded_fails_the_call_and_keeps_the_session_in_step()
  local c, stream = open()
  local UUID_ARRAY = 2951
  stream:push(backend.row_description({ { "u", UUID_ARRAY } }) .. backend.data_row({ "{secret-value}" })
    .. backend.data_row({ "{other}" }) .. backend.command_complete("SELECT 2") .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "SELECT u")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ProtocolError))
  self:assert_false(tostring(err):find("secret", 1, true) ~= nil)
  self:assert_false(c:is_closed())
  stream:push(backend.row_description({ { "n", INT4 } }) .. backend.data_row({ "7" }) .. backend.command_complete("SELECT 1")
    .. backend.ready("I"))
  self:assert_equal(7, c:query("SELECT 7 AS n"):first().n)
end

function T:test_a_value_of_an_earlier_statement_that_cannot_be_decoded_is_ignored()
  local c, stream = open()
  stream:push(backend.row_description({ { "u", 2951 } }) .. backend.data_row({ "{bad}" }) .. backend.command_complete("SELECT 1")
    .. backend.row_description({ { "n", INT4 } }) .. backend.data_row({ "7" }) .. backend.command_complete("SELECT 1")
    .. backend.ready("I"))
  self:assert_equal(7, c:query("SELECT u; SELECT n"):first().n)
end

function T:test_parameter_status_and_notices_between_replies_are_handled()
  local seen = {}
  local c, stream = open({ on_notice = function(n) seen[#seen + 1] = n end })
  stream:push(backend.parameter_status("TimeZone", "Europe/Paris") .. backend.notice({ sqlstate = "00000", message = "hello" })
    .. backend.command_complete("SET") .. backend.ready("I"))
  c:execute("SET TimeZone = 'Europe/Paris'")
  self:assert_equal("Europe/Paris", c:parameter("TimeZone"))
  self:assert_equal("hello", seen[1].message)
end

-- Extended protocol ---------------------------------------------------------------------------------------------

local function parse_replies(param_oids, fields)
  local out = backend.parse_complete() .. backend.parameter_description(param_oids)
  out = out .. (fields and backend.row_description(fields) or backend.no_data())
  return out .. backend.ready("I")
end

function T:test_parameters_are_bound_in_the_binary_format_of_the_inferred_type_and_the_statement_is_cached()
  local c, stream, mark = open()
  stream:push(parse_replies({ INT4, TEXT }, { { "n", INT4 }, { "t", TEXT } }))
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\5", "abc" }) .. backend.command_complete("SELECT 1")
    .. backend.ready("I"))
  local rs = c:query("SELECT ?::int4, ?::text", { 5, "abc" })
  self:assert_equal(5, rs:first().n)
  self:assert_equal("abc", rs:first().t)
  local wire = since(stream, mark)
  local name = wire:match("hecate_s%d+")
  self:assert_equal(messages.parse(name, "SELECT $1::int4, $2::text", {}) .. messages.describe("S", name) .. messages.sync() ..
    messages.bind("", name, { 1, 0 }, { "\0\0\0\5", "abc" }, { 1, 1 }) .. messages.execute("", 0) .. messages.sync(), wire)
  -- the second call does not parse again
  local before = #stream.writes
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\6", "x" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  self:assert_equal(6, c:query("SELECT ?::int4, ?::text", { 6, "x" }):first().n)
  self:assert_equal(before + 1, #stream.writes)
  self:assert_equal("B", stream.writes[#stream.writes]:sub(1, 1))
end

function T:test_null_and_named_parameters()
  local c, stream, mark = open()
  stream:push(parse_replies({ TEXT, TEXT }))
  stream:push(backend.bind_complete() .. backend.command_complete("INSERT 0 1") .. backend.ready("I"))
  local rs = c:execute("INSERT INTO t VALUES (:a, :b)", { a = "x", b = sql.NULL })
  self:assert_equal(1, rs:affected())
  local wire = since(stream, mark)
  self:assert_match("INSERT INTO t VALUES %(%$1, %$2%)", wire)
  self:assert_match("\255\255\255\255", wire)
end

function T:test_a_parameter_that_does_not_fit_or_a_wrong_count_is_refused_before_sending()
  local c, stream = open()
  stream:push(parse_replies({ 21 }))
  local ok, err = pcall(c.query, c, "SELECT ?::int2", { 70000 })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  self:assert_nil(err.message:find("70000", 1, true))
  local written = #stream.writes
  local ok2, err2 = pcall(c.query, c, "SELECT ?::int2", { 1, 2 })
  self:assert_false(ok2)
  self:assert_true(core.is_instance_of(err2, core.ArgumentError))
  self:assert_equal(written, #stream.writes)
  self:assert_false(c:is_closed())
end

function T:test_an_error_while_preparing_is_raised_and_the_connection_continues()
  local c, stream = open()
  stream:push(backend.error_response({ sqlstate = "42P01", message = 'relation "nope" does not exist' }) .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "SELECT * FROM nope WHERE a = ?", { 1 })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.SyntaxError))
  self:assert_false(c:is_closed())
end

function T:test_a_statement_whose_result_type_changed_is_prepared_again_once()
  local c, stream = open()
  stream:push(parse_replies({ INT4 }, { { "a", INT4 } }))
  stream:push(backend.error_response({ sqlstate = "0A000", message = "cached plan must not change result type" }) .. backend.ready("I"))
  stream:push(parse_replies({ INT4 }, { { "a", TEXT } }))
  stream:push(backend.bind_complete() .. backend.data_row({ "x" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  self:assert_equal("x", c:query("SELECT * FROM t WHERE a = ?", { 1 }):scalar())
end

function T:test_a_statement_the_server_forgot_is_prepared_again_once_and_a_second_failure_is_raised()
  local c, stream = open()
  stream:push(parse_replies({ INT4 }, { { "a", INT4 } }))
  -- 26000: invalid_sql_statement_name (DISCARD ALL, a pooler failover): prepare again
  stream:push(backend.error_response({ sqlstate = "26000", message = 'prepared statement "hecate_s1" does not exist' }) .. backend.ready("I"))
  stream:push(parse_replies({ INT4 }, { { "a", INT4 } }))
  stream:push(backend.bind_complete() .. backend.data_row({ string.pack(">i4", 7) }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  self:assert_equal(7, c:query("SELECT ?::int4 AS a -- forgotten", { 1 }):scalar())
  -- a second 26000 in a row is not retried again
  local d, other = open()
  other:push(parse_replies({ INT4 }, { { "a", INT4 } }))
  other:push(backend.error_response({ sqlstate = "26000", message = "gone" }) .. backend.ready("I"))
  other:push(parse_replies({ INT4 }, { { "a", INT4 } }))
  other:push(backend.error_response({ sqlstate = "26000", message = "gone again" }) .. backend.ready("I"))
  local ok = pcall(d.query, d, "SELECT ?::int4 AS a -- forgotten twice", { 1 })
  self:assert_false(ok)
  self:assert_false(d:is_closed())
end

function T:test_a_prepared_statement_is_reusable_and_closed_with_the_next_exchange()
  local c, stream, mark = open()
  stream:push(parse_replies({ INT4 }, { { "a", INT4 } }))
  local statement = c:prepare("SELECT ?::int4 AS a")
  self:assert_true(core.implements(statement, sql.Statement))
  for i = 1, 2 do
    stream:push(backend.bind_complete() .. backend.data_row({ string.pack(">i4", i) }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
    self:assert_equal(i, statement:query({ i }):scalar())
  end
  statement:close()
  statement:close()
  self:assert_error(function() statement:execute({ 1 }) end, { class = core.StateError })
  local name = since(stream, mark):match("hecate_s%d+")
  stream:push(parse_replies({ INT4 }))
  stream:push(backend.close_complete() .. backend.bind_complete() .. backend.command_complete("SELECT 0") .. backend.ready("I"))
  -- the close rides with the next extended exchange (it follows the Parse of the new statement's own batch)
  c:query("SELECT ?::int4 -- other", { 1 })
  self:assert_true(since(stream, mark):find(messages.close("S", name), 1, true) ~= nil)
end

function T:test_the_statement_cache_forgets_the_least_recently_used()
  local c, stream = open({ statement_cache_size = 1 })
  stream:push(parse_replies({ INT4 })) stream:push(backend.bind_complete() .. backend.command_complete("SELECT 0") .. backend.ready("I"))
  c:query("SELECT ?::int4 -- one", { 1 })
  stream:push(parse_replies({ INT4 })) stream:push(backend.bind_complete() .. backend.command_complete("SELECT 0") .. backend.ready("I"))
  c:query("SELECT ?::int4 -- two", { 1 })
  -- the exchange that runs the second closes the first on the server
  self:assert_equal("C", stream.writes[#stream.writes]:sub(1, 1))
end

function T:test_a_copy_statement_through_query_is_refused_and_the_session_recovers()
  local c, stream = open()
  stream:push(backend.copy_in_response(0, 1) .. backend.error_response({ sqlstate = "57014", message = "COPY from stdin failed" })
    .. backend.ready("I"))
  local ok, err = pcall(c.query, c, "COPY t FROM STDIN")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  self:assert_equal(messages.copy_fail("COPY needs copy_from"), stream.writes[#stream.writes])
  self:assert_false(c:is_closed())
end

function T:test_the_statement_cache_is_also_bounded_in_bytes()
  local c, stream = open({ statement_cache_bytes = 300 })
  local function prepare(text)
    stream:push(backend.parse_complete() .. backend.parameter_description({}) .. backend.row_description({ { "n", INT4 } })
      .. backend.ready("I"))
    c:_cached(text) -- the path of a query with parameters; `prepare` hands the statement to its caller
  end
  local first, second = "SELECT 1 AS n -- " .. ("a"):rep(150), "SELECT 2 AS n -- " .. ("b"):rep(150)
  prepare(first)
  self:assert_true(c._cache[first] ~= nil)
  prepare(second)
  self:assert_nil(c._cache[first])
  self:assert_true(c._cache[second] ~= nil)
  self:assert_equal(1, #c._to_close)
  -- A statement larger than the whole cache is kept until the next one: it is about to be run.
  local huge = "SELECT 3 AS n -- " .. ("c"):rep(1000)
  prepare(huge)
  self:assert_true(c._cache[huge] ~= nil)
end

-- Transactions, reset, ping --------------------------------------------------------------------------------------

function T:test_transactions_use_begin_commit_and_rollback()
  local c, stream, mark = open()
  stream:push(backend.command_complete("BEGIN") .. backend.ready("T") .. backend.command_complete("COMMIT") .. backend.ready("I"))
  self:assert_equal(9, c:transaction(function() return 9 end))
  self:assert_equal(messages.query("BEGIN") .. messages.query("COMMIT"), since(stream, mark))
  stream:push(backend.command_complete("BEGIN") .. backend.ready("T") .. backend.command_complete("ROLLBACK") .. backend.ready("I"))
  local ok = pcall(c.transaction, c, function() error("boom", 0) end)
  self:assert_false(ok)
  self:assert_equal(messages.query("ROLLBACK"), stream.writes[#stream.writes])
end

function T:test_reset_rolls_back_an_open_transaction_then_discards_everything()
  local c, stream, mark = open()
  stream:push(backend.command_complete("BEGIN") .. backend.ready("T"))
  c:execute("BEGIN")
  stream:push(backend.command_complete("ROLLBACK") .. backend.ready("I") .. backend.command_complete("DISCARD ALL") .. backend.ready("I"))
  c:reset()
  self:assert_equal(messages.query("BEGIN") .. messages.query("ROLLBACK") .. messages.query("DISCARD ALL"), since(stream, mark))
end

function T:test_ping_is_true_while_the_server_answers_and_false_after_a_failure()
  local c, stream = open()
  stream:push(backend.empty_query() .. backend.ready("I"))
  self:assert_true(c:ping())
  self:assert_false(c:ping()) -- the stream ends
  self:assert_true(c:is_closed())
  self:assert_false(c:ping())
end

function T:test_the_descriptor_reports_the_dialect_and_the_server_version()
  local c = open()
  local d = c:descriptor()
  self:assert_equal("postgresql", d.dialect)
  self:assert_equal("16.2", d.version)
  self:assert_true(d.capabilities.returning)
end

function T:test_an_expression_tree_is_translated_and_sent()
  local query = require("hecate.query")
  local c, stream, mark = open()
  local users = query.relation("users", { attribute_names = { "id" } })
  stream:push(parse_replies({ INT4 }, { { "id", INT4 } }))
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\1" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  local rs = c:query(query.from(users):selection(users.id:equals(1)):projection(users.id))
  self:assert_equal(1, rs:scalar())
  self:assert_match('FROM "users"', since(stream, mark))
end

return core.finalise(T)
