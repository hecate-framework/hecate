---@diagnostic disable: undefined-field, invisible
-- COPY, LISTEN/NOTIFY, cancellation and pipelining, with the server played on a scripted stream.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local Connection = require("hecate.postgresql.connection")
local backend = require("hecate.postgresql.backend")
local messages = require("hecate.postgresql.messages")
local postgresql = require("hecate.postgresql")
local ScriptedStream = require("hecate.postgresql.scripted")
local T = test.Case("PostgresqlSessionTest")

local INT4, TEXT = 23, 25

local function open(extra, stream_options)
  local so = stream_options or {}
  so.replies = { backend.auth_ok(), backend.parameter_status("server_version", "16.2"),
    backend.parameter_status("client_encoding", "UTF8"), backend.backend_key_data(77, "\9\8\7\6"), backend.ready("I") }
  local stream = ScriptedStream(so)
  local options = { user = "bob", host = "h", port = 5432 }
  for k, v in pairs(extra or {}) do options[k] = v end
  local connection = Connection.establish(stream, options)
  return connection, stream, #stream.writes
end

local function since(stream, mark) return table.concat(stream.writes, "", mark + 1) end

-- COPY ----------------------------------------------------------------------------------------------------------

function T:test_copy_from_sends_the_chunks_and_returns_the_row_count()
  local c, stream, mark = open()
  stream:push(backend.copy_in_response(0, 2) .. backend.command_complete("COPY 3") .. backend.ready("I"))
  local rows = c:copy_from("COPY t (a, b) FROM STDIN", { "1\tone\n2\ttw", "o\n", "3\tthree\n" })
  self:assert_equal(3, rows)
  local wire = since(stream, mark)
  self:assert_equal(messages.query("COPY t (a, b) FROM STDIN"), stream.writes[mark + 1])
  self:assert_equal(messages.copy_data("1\tone\n2\ttw") .. messages.copy_data("o\n") .. messages.copy_data("3\tthree\n")
    .. messages.copy_done(), wire:sub(#stream.writes[mark + 1] + 1))
end

function T:test_copy_from_takes_a_function_and_buffers_small_chunks()
  local c, stream, mark = open()
  stream:push(backend.copy_in_response(0, 1) .. backend.command_complete("COPY 1000") .. backend.ready("I"))
  local n = 0
  local rows = c:copy_from("COPY t FROM STDIN", function()
    n = n + 1
    if n <= 1000 then return "row\n" end
  end)
  self:assert_equal(1000, rows)
  self:assert_true(#stream.writes - mark < 10) -- one write per 64 KiB, not per chunk
end

function T:test_a_failing_source_aborts_the_copy_and_keeps_the_session()
  local c, stream, mark = open()
  stream:push(backend.copy_in_response(0, 1) .. backend.error_response({ sqlstate = "57014", message = "COPY from stdin failed: the source" })
    .. backend.ready("I"))
  local boom = core.Error("source broke")
  local ok, err = pcall(c.copy_from, c, "COPY t FROM STDIN", function() error(boom, 0) end)
  self:assert_false(ok)
  self:assert_true(err == boom)
  self:assert_false(c:is_closed())
  self:assert_equal(messages.copy_fail("the source of the data failed"), stream.writes[#stream.writes])
end

function T:test_a_copy_error_from_the_server_is_raised_after_the_exchange_is_drained()
  local c, stream = open()
  stream:push(backend.copy_in_response(0, 1) .. backend.error_response({ sqlstate = "22P04", message = "bad data" })
    .. backend.ready("I"))
  local ok, err = pcall(c.copy_from, c, "COPY t FROM STDIN", { "x\n" })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.DatabaseError))
  self:assert_false(c:is_closed())
end

function T:test_copy_from_refuses_a_statement_that_is_not_copy_from_stdin()
  local c, stream = open()
  stream:push(backend.error_response({ sqlstate = "42601", message = "syntax error" }) .. backend.ready("I"))
  self:assert_error(function() c:copy_from("SELEC", {}) end, { class = sql.SyntaxError })
  stream:push(backend.copy_out_response(0, 1) .. backend.copy_data("x\n") .. backend.copy_done() .. backend.command_complete("COPY 1")
    .. backend.ready("I"))
  self:assert_error(function() c:copy_from("COPY t TO STDOUT", {}) end, { class = core.ArgumentError })
  self:assert_error(function() c:copy_from("COPY t FROM STDIN", 42) end, { class = core.ArgumentError })
  self:assert_false(c:is_closed())
end

function T:test_copy_to_calls_the_sink_for_each_chunk()
  local c, stream = open()
  stream:push(backend.copy_out_response(0, 2) .. backend.copy_data("1\ta\n") .. backend.copy_data("2\tb\n") .. backend.copy_done()
    .. backend.command_complete("COPY 2") .. backend.ready("I"))
  local seen = {}
  local rows = c:copy_to("COPY t TO STDOUT", function(chunk) seen[#seen + 1] = chunk end)
  self:assert_equal(2, rows)
  self:assert_equal("2\tb\n", seen[2])
end

function T:test_copy_to_without_a_sink_returns_the_chunks()
  local c, stream = open()
  stream:push(backend.copy_out_response(0, 1) .. backend.copy_data("x\n") .. backend.copy_done() .. backend.command_complete("COPY 1")
    .. backend.ready("I"))
  local rows, chunks = c:copy_to("COPY t TO STDOUT")
  self:assert_equal(1, rows)
  self:assert_equal("x\n", chunks[1])
end

function T:test_a_failing_sink_drains_the_stream_and_keeps_the_session()
  local c, stream = open()
  stream:push(backend.copy_out_response(0, 1) .. backend.copy_data("a") .. backend.copy_data("b") .. backend.copy_done()
    .. backend.command_complete("COPY 2") .. backend.ready("I"))
  local boom = core.Error("sink broke")
  local calls = 0
  local ok, err = pcall(c.copy_to, c, "COPY t TO STDOUT", function() calls = calls + 1 error(boom, 0) end)
  self:assert_false(ok)
  self:assert_true(err == boom)
  self:assert_equal(1, calls)
  self:assert_false(c:is_closed())
  self:assert_equal("idle", c:transaction_status())
end

function T:test_a_server_error_during_copy_to_is_raised()
  local c, stream = open()
  stream:push(backend.copy_out_response(0, 1) .. backend.copy_data("a") .. backend.error_response({ sqlstate = "57014", message = "canceling statement" })
    .. backend.ready("I"))
  local ok, err = pcall(c.copy_to, c, "COPY t TO STDOUT", function() end)
  self:assert_false(ok)
  self:assert_equal("57014", err.context.sqlstate)
  self:assert_false(c:is_closed())
end

-- LISTEN / NOTIFY -------------------------------------------------------------------------------------------------

function T:test_listen_quotes_the_channel_as_an_identifier()
  local c, stream, mark = open()
  stream:push(backend.command_complete("LISTEN") .. backend.ready("I") .. backend.command_complete("UNLISTEN") .. backend.ready("I"))
  c:listen('we"ird')
  c:unlisten("jobs")
  self:assert_equal(messages.query('LISTEN "we""ird"') .. messages.query('UNLISTEN "jobs"'), since(stream, mark))
  self:assert_error(function() c:listen("") end, { class = core.ArgumentError })
  self:assert_error(function() c:listen("a\0b") end, { class = core.ArgumentError })
  self:assert_error(function() c:listen(string.rep("x", 64)) end, { class = core.ArgumentError })
end

function T:test_notifications_that_arrive_during_an_exchange_are_queued_in_order()
  local c, stream = open()
  stream:push(backend.notification(5, "jobs", "one") .. backend.command_complete("SELECT") .. backend.notification(5, "jobs", "two")
    .. backend.ready("I"))
  c:query("SELECT 1")
  local first = c:next_notification()
  self:assert_equal("one", first.payload)
  self:assert_equal(5, first.pid)
  self:assert_equal("two", c:next_notification().payload)
end

function T:test_on_notification_gets_them_instead_of_the_queue()
  local got = {}
  local c, stream = open({ on_notification = function(n) got[#got + 1] = n end })
  stream:push(backend.notification(5, "jobs", "x") .. backend.command_complete("SELECT") .. backend.ready("I"))
  c:query("SELECT 1")
  self:assert_equal("jobs", got[1].channel)
end

function T:test_next_notification_waits_and_a_cancelled_wait_loses_nothing()
  local c, stream = open(nil, { wait = true })
  local ok, err = pcall(reactor.deadline, 0.02, c.next_notification, c)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
  self:assert_false(c:is_closed())
  reactor.fork(function()
    reactor.sleep(0.01)
    stream:push(backend.notification(9, "c", "late"))
  end)
  self:assert_equal("late", c:next_notification().payload)
end

function T:test_the_queue_is_bounded_and_drops_the_oldest()
  local c, stream = open({ max_queued_notifications = 2 })
  stream:push(backend.notification(1, "c", "1") .. backend.notification(1, "c", "2") .. backend.notification(1, "c", "3")
    .. backend.command_complete("SELECT") .. backend.ready("I"))
  c:query("SELECT 1")
  self:assert_equal("2", c:next_notification().payload)
  self:assert_equal("3", c:next_notification().payload)
end

function T:test_a_fatal_error_while_waiting_closes_the_connection()
  local c, stream = open()
  stream:push(backend.error_response({ severity = "FATAL", sqlstate = "57P01", message = "terminating connection" }))
  local ok, err = pcall(c.next_notification, c)
  self:assert_false(ok)
  self:assert_equal("57P01", err.context.sqlstate)
  self:assert_true(c:is_closed())
  self:assert_nil(c:next_notification())
end

function T:test_notify_binds_the_channel_and_the_payload()
  local c, stream, mark = open()
  stream:push(backend.parse_complete() .. backend.parameter_description({ TEXT, TEXT }) .. backend.row_description({ { "pg_notify", 2278 } })
    .. backend.ready("I"))
  stream:push(backend.bind_complete() .. backend.data_row({ "" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  c:notify("jobs", "it's \"data\"")
  local wire = since(stream, mark)
  self:assert_true(wire:find("it's \"data\"", 1, true) ~= nil)
  self:assert_true(wire:find("pg_notify($1, $2)", 1, true) ~= nil)
end

-- Cancellation ---------------------------------------------------------------------------------------------------

function T:test_cancel_sends_a_cancel_request_on_a_new_connection()
  local other = ScriptedStream()
  local c = open({ opener = function() return other end })
  self:assert_true(c:cancel())
  self:assert_equal(messages.cancel_request(77, "\9\8\7\6"), other:written())
  self:assert_true(other.closed)
end

function T:test_cancel_uses_tls_when_the_connection_did()
  local raw = ScriptedStream({ replies = { "S" } })
  local secured = ScriptedStream()
  local main = ScriptedStream({ replies = { "S" } })
  local session = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("client_encoding", "UTF8"),
    backend.backend_key_data(77, "\9\8\7\6"), backend.ready("I") } })
  local c = Connection.establish(main, { user = "bob", host = "h", port = 5432, tls = true, opener = function() return raw end,
    tls_upgrade = function() return session end })
  -- the cancel connection is upgraded by the same hook: give it the stream that records the request
  local upgrades = 0
  c._options.tls_upgrade = function() upgrades = upgrades + 1 return secured end
  self:assert_true(c:cancel())
  self:assert_equal(1, upgrades)
  self:assert_equal(messages.ssl_request(), raw:written())
  self:assert_equal(messages.cancel_request(77, "\9\8\7\6"), secured:written())
end

function T:test_an_expired_deadline_cancels_the_statement_on_the_server_and_closes()
  local other = ScriptedStream()
  local c = open({ opener = function() return other end }, { wait = true })
  local ok, err = pcall(reactor.deadline, 0.02, c.query, c, "SELECT pg_sleep(10)")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
  self:assert_equal(messages.cancel_request(77, "\9\8\7\6"), other:written())
  self:assert_true(other.closed)
  self:assert_true(c:is_closed())
end

function T:test_a_cancel_request_that_cannot_be_sent_still_ends_the_call_with_the_deadline()
  local c = open({ opener = function() error(core.NetworkError("down"), 0) end }, { wait = true })
  local ok, err = pcall(reactor.deadline, 0.02, c.query, c, "SELECT 1")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
  self:assert_true(c:is_closed())
end

function T:test_an_encrypted_session_never_sends_its_cancel_key_in_clear_text()
  local plain = ScriptedStream({ replies = { "N" } })
  local session = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("client_encoding", "UTF8"),
    backend.backend_key_data(77, "\9\8\7\6"), backend.ready("I") } })
  local c = Connection.establish(ScriptedStream({ replies = { "S" } }), { user = "bob", host = "h", port = 5432, tls = "prefer",
    opener = function() return plain end, tls_upgrade = function() return session end })
  c._options.tls_upgrade = nil
  self:assert_false(c:cancel())
  self:assert_equal(messages.ssl_request(), plain:written())
  self:assert_true(plain.closed)
end

function T:test_a_dropped_notification_is_logged_without_its_content()
  local records = {}
  local logger = { log = function(_, severity, message, fields) records[#records + 1] = { severity, message, fields } end }
  local c, stream = open({ max_queued_notifications = 1, logger = logger })
  stream:push(backend.notification(1, "secret-channel", "secret-1") .. backend.notification(1, "secret-channel", "secret-2")
    .. backend.notification(1, "secret-channel", "secret-3") .. backend.command_complete("SELECT") .. backend.ready("I"))
  c:query("SELECT 1")
  self:assert_equal(1, #records) -- the first drop, not every one
  self:assert_equal("warning", records[1][1])
  self:assert_equal("postgresql.notification_dropped", records[1][2])
  self:assert_equal(1, records[1][3].dropped)
  self:assert_equal("secret-3", c:next_notification().payload)
end

function T:test_notifications_and_notices_are_read_only_values()
  local notices = {}
  local c, stream = open({ on_notice = function(notice) notices[#notices + 1] = notice end })
  stream:push(backend.notification(5, "jobs", "one") .. backend.notice({ severity = "WARNING", sqlstate = "01000",
    message = "careful" }) .. backend.command_complete("SELECT") .. backend.ready("I"))
  c:query("SELECT 1")
  local notification = c:next_notification()
  self:assert_true(core.is_instance_of(notification, postgresql.Notification))
  self:assert_equal("jobs", notification.channel)
  self:assert_false(pcall(function() notification.channel = "other" end))
  self:assert_true(core.is_instance_of(notices[1], postgresql.Notice))
  self:assert_equal("careful", notices[1].message)
  self:assert_false(pcall(function() notices[1].message = "other" end))
end

function T:test_cancel_is_best_effort()
  local c = open()
  self:assert_false(c:cancel()) -- no way to open another connection
  local failing = open({ opener = function() error(core.NetworkError("down"), 0) end })
  self:assert_false(failing:cancel())
  self:assert_false(failing:is_closed())
  failing:close()
  self:assert_false(failing:cancel())
end

-- Pipelining -----------------------------------------------------------------------------------------------------

local function prepare_replies(oids, fields)
  return backend.parse_complete() .. backend.parameter_description(oids) .. (fields and backend.row_description(fields) or backend.no_data())
    .. backend.ready("I")
end

function T:test_a_pipeline_prepares_then_runs_everything_in_two_writes_and_reports_each_result()
  local c, stream, mark = open()
  stream:push(prepare_replies({ INT4 }, { { "a", INT4 } }) .. prepare_replies({ TEXT }))
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\1" }) .. backend.command_complete("SELECT 1") .. backend.ready("I")
    .. backend.bind_complete() .. backend.command_complete("INSERT 0 1") .. backend.ready("I")
    .. backend.bind_complete() .. backend.data_row({ "\0\0\0\3" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  local results = c:pipeline(function(p)
    p:query("SELECT ?::int4 AS a", { 1 })
    p:execute("INSERT INTO t VALUES (?)", { "x" })
    p:query("SELECT ?::int4 AS a", { 3 })
  end)
  self:assert_equal(3, #results)
  self:assert_equal(1, results[1]:scalar())
  self:assert_equal(1, results[2]:affected())
  self:assert_equal(3, results[3]:scalar())
  self:assert_equal(2, #stream.writes - mark)
end

function T:test_an_error_in_a_pipeline_stops_that_statement_only()
  local c, stream = open()
  stream:push(prepare_replies({ INT4 }, { { "a", INT4 } }))
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\1" }) .. backend.command_complete("SELECT 1") .. backend.ready("I")
    .. backend.error_response({ sqlstate = "23505", message = "duplicate key" }) .. backend.ready("I")
    .. backend.bind_complete() .. backend.data_row({ "\0\0\0\3" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  local results = c:pipeline(function(p)
    p:query("SELECT ?::int4 AS a", { 1 })
    p:query("SELECT ?::int4 AS a", { 2 })
    p:query("SELECT ?::int4 AS a", { 3 })
  end)
  self:assert_equal(1, results[1]:scalar())
  self:assert_true(core.is_instance_of(results[2], sql.IntegrityViolationError))
  self:assert_equal(3, results[3]:scalar())
  self:assert_false(c:is_closed())
  self:assert_equal("idle", c:transaction_status())
end

function T:test_a_statement_that_cannot_be_prepared_gives_its_error_and_the_others_run()
  local c, stream = open()
  stream:push(backend.error_response({ sqlstate = "42P01", message = 'relation "x" does not exist' }) .. backend.ready("I")
    .. prepare_replies({}, { { "a", INT4 } }))
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\7" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  local results = c:pipeline(function(p)
    p:query("SELECT * FROM x")
    p:query("SELECT 7 AS a")
  end)
  self:assert_true(core.is_instance_of(results[1], sql.SyntaxError))
  self:assert_equal(7, results[2]:scalar())
end

function T:test_a_parameter_that_does_not_fit_is_that_statements_error_and_is_not_sent()
  local c, stream = open()
  stream:push(prepare_replies({ 21 }))
  stream:push(backend.bind_complete() .. backend.command_complete("SELECT 0") .. backend.ready("I"))
  local results = c:pipeline(function(p)
    p:query("SELECT ?::int2", { 70000 })
    p:query("SELECT ?::int2", { 1 })
  end)
  self:assert_true(core.is_instance_of(results[1], core.ArgumentError))
  self:assert_equal(0, results[2]:count())
end

function T:test_an_empty_pipeline_sends_nothing_and_a_broken_stream_closes()
  local c, stream, mark = open()
  self:assert_equal(0, #c:pipeline(function() end))
  self:assert_equal(0, #stream.writes - mark)
  local ok = pcall(c.pipeline, c, function(p) p:query("SELECT 1") end)
  self:assert_false(ok)
  self:assert_true(c:is_closed())
end

function T:test_a_cached_statement_is_not_prepared_again_by_a_pipeline()
  local c, stream, mark = open()
  stream:push(prepare_replies({ INT4 }, { { "a", INT4 } }))
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\1" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  c:query("SELECT ?::int4 AS a", { 1 })
  local after = #stream.writes
  stream:push(backend.bind_complete() .. backend.data_row({ "\0\0\0\2" }) .. backend.command_complete("SELECT 1") .. backend.ready("I"))
  local results = c:pipeline(function(p) p:query("SELECT ?::int4 AS a", { 2 }) end)
  self:assert_equal(2, results[1]:scalar())
  self:assert_equal(after + 1, #stream.writes)
end

function T:test_a_pipeline_larger_than_the_cache_keeps_every_statement_it_still_needs()
  local c, stream, mark = open({ statement_cache_size = 1 })
  stream:push(prepare_replies({ INT4 }) .. prepare_replies({ TEXT }))
  stream:push(backend.bind_complete() .. backend.command_complete("SELECT 0") .. backend.ready("I")
    .. backend.bind_complete() .. backend.command_complete("SELECT 0") .. backend.ready("I"))
  local results = c:pipeline(function(p)
    p:query("SELECT ?::int4 -- one", { 1 })
    p:query("SELECT ?::text -- two", { "x" })
  end)
  self:assert_equal(2, #results)
  for _, r in ipairs(results) do self:assert_true(core.is_instance_of(r, sql.ResultSet)) end
  -- the statement evicted by the second Parse is used by the first Bind: its Close must not ride in the same write
  local run = stream.writes[#stream.writes]
  self:assert_true(run:find(messages.close("S", "hecate_s1"), 1, true) == nil)
  self:assert_equal(2, #stream.writes - mark)
end


function T:test_copy_both_response_is_a_protocol_violation_and_closes()
  local c, stream = open()
  stream:push(backend.message("W", "\0\0\0\0\0"))
  local ok, err = pcall(c.copy_from, c, "COPY t FROM STDIN", { "x\n" })
  self:assert_false(ok)
  self:assert_equal("hecate.postgresql.ProtocolViolationError", err.code)
  self:assert_true(c:is_closed())
  self:assert_true(stream.closed)
end

function T:test_a_cancellation_in_the_source_of_copy_from_is_rethrown_and_closes()
  local c, stream = open()
  stream:push(backend.copy_in_response(0, 1))
  local boom = core.CancellationError("cancelled")
  local ok, err = pcall(c.copy_from, c, "COPY t FROM STDIN", function() error(boom, 0) end)
  self:assert_false(ok)
  self:assert_true(err == boom)
  self:assert_true(c:is_closed())
end

function T:test_cancel_closes_the_opened_stream_when_the_tls_negotiation_raises()
  local raw = ScriptedStream({ replies = { "S" } })
  local main = ScriptedStream({ replies = { "S" } })
  local session = ScriptedStream({ replies = { backend.auth_ok(), backend.parameter_status("client_encoding", "UTF8"),
    backend.backend_key_data(77, "\9\8\7\6"), backend.ready("I") } })
  local c = Connection.establish(main, { user = "bob", host = "h", port = 5432, tls = true, opener = function() return raw end,
    tls_upgrade = function() return session end })
  c._options.tls_upgrade = function() error(core.NetworkError("handshake"), 0) end
  self:assert_false(c:cancel())
  self:assert_true(raw.closed)
end

return core.finalise(T)
