---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The Lua layer over a double of the native module: options, calls, errors, cancellation, COPY, notifications.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local log = require("hecate.log")
local postgresql = require("hecate.postgresql")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local Double = dofile(here:match("^(.*)/[^/]*$") .. "/double.lua")
local T = test.Case("PostgresqlSessionTest")

local function open(respond, extra)
  local native = Double.new(respond)
  local options = { user = "bob", native = native }
  for key, value in pairs(extra or {}) do options[key] = value end
  return postgresql.connect(options), native
end

local function calls(native, from)
  local names = {}
  for i = from or 1, #native.calls do names[#names + 1] = native.calls[i][1] end
  return table.concat(names, " ")
end

-- The conformance suite leaves some connections lent to a pool it closes: they are closed after each test.
local opened = {}
local Tracked = core.class("TrackedDriver", nil, { implements = { sql.Driver } })
function Tracked:connect(target)
  local connection = postgresql.Driver({ native = Double.new() }):connect(target)
  opened[#opened + 1] = connection
  return connection
end
function Tracked:descriptor() return postgresql.Driver():descriptor() end
core.finalise(Tracked)

sql.conformance.add(T, { make_driver = function() return Tracked() end, target = "postgresql://bob@localhost/app" })

function T:tear_down()
  for _, connection in ipairs(opened) do connection:close() end
  opened = {}
end

function T:test_a_certificate_refused_on_a_local_server_names_the_way_out()
  local function failing(reason)
    return function(name)
      if name == "open" then return nil, { kind = "tls", reason = reason, message = "invalid peer certificate" } end
    end
  end
  local function message(reason, extra)
    local ok, err = pcall(open, failing(reason), extra)
    self:assert_false(ok)
    return err.message
  end
  self:assert_match("sslmode=disable", message("untrusted_issuer"))
  self:assert_match("sslmode=disable", message("name_mismatch", { host = "127.0.0.1" }))
  -- not for a host that is not local, not when TLS was asked for, not when the certificate is not the cause
  self:assert_false(message("untrusted_issuer", { host = "db.example.org" }):find("sslmode", 1, true) ~= nil)
  self:assert_false(message("untrusted_issuer", { tls = true }):find("sslmode", 1, true) ~= nil)
  self:assert_false(message("tls_unsupported"):find("sslmode", 1, true) ~= nil)
end

function T:test_the_options_become_the_configuration_of_the_module()
  local c, native = open(nil, { password = "secret", tls = { ca_pem = "PEM" }, parameters = { search_path = "app" } })
  local config = native.config
  self:assert_equal("localhost", config.host)
  self:assert_equal(5432, config.port)
  self:assert_equal("require", config.tls)
  self:assert_equal("PEM", config.ca_pem)
  self:assert_equal("app", config.options.search_path)
  self:assert_equal("on", config.options.standard_conforming_strings)
  self:assert_equal(256, config.statement_cache_size)
  self:assert_equal(5 * 1024 * 1024, config.statement_cache_bytes)
  self:assert_equal("16.2", c:server_version())
  self:assert_equal(7, c:backend_pid())
  self:assert_false(c:is_secure())
  c:close()
end

function T:test_tls_is_required_by_default_for_a_host_that_is_not_local()
  for host, expected in pairs({ ["db.example.org"] = "require", ["10.0.0.5"] = "require", ["127.example.org"] = "require",
    localhost = "prefer", ["127.1.2.3"] = "prefer", ["::1"] = "prefer", ["/run/postgresql"] = "disable" }) do
    local c, native = open(nil, { host = host })
    self:assert_equal(expected, native.config.tls, host)
    c:close()
  end
end

function T:test_the_values_the_module_builds()
  local c, native = open()
  local build = native.constructors
  self:assert_true(build.null == sql.NULL)
  self:assert_equal("2024-02-29", tostring(build.date(2024, 2, 29)))
  self:assert_equal("2024-02-29 01:02:03.500000Z", tostring(build.timestamp(2024, 2, 29, 1, 2, 3.5, 0)))
  self:assert_equal("-1.50", build.decimal("-1.50").text)
  self:assert_equal("12345678-1234-5678-1234-567812345678", tostring(build.uuid("12345678-1234-5678-1234-567812345678")))
  c:close()
end

function T:test_a_url_gives_the_options()
  local o = postgresql.parse_url("postgresql://bob:p%40ss@db.example:6543/app?sslmode=require&application_name=web&connect_timeout=2.5")
  self:assert_equal("p@ss", o.password)
  self:assert_equal(6543, o.port)
  self:assert_equal(true, o.tls)
  self:assert_equal(2.5, o.connect_timeout)
  self:assert_equal(false, postgresql.parse_url("postgres://u@h/d?sslmode=disable").tls)
  self:assert_equal("prefer", postgresql.parse_url("postgres://u@h/d?sslmode=allow").tls)
  for _, url in ipairs({ "mysql://u@h/d", "postgres://u@h/d?sslmode=bogus", "postgres://u@h/d?unknown=1",
    "postgres://u@h/d?connect_timeout=nan", "postgres://u@h/d?connect_timeout=0x10" }) do
    self:assert_error(function() postgresql.parse_url(url) end, { class = core.ArgumentError })
  end
end

function T:test_the_driver_does_not_hold_its_default_password_in_a_field()
  local native = Double.new()
  local driver = postgresql.Driver({ user = "bob", password = "hunter2", native = native })
  local seen = {}
  local function holds(value)
    if value == "hunter2" then return true end
    if type(value) ~= "table" or seen[value] then return false end
    seen[value] = true
    for key, item in next, value do
      if holds(key) or holds(item) then return true end
    end
    return false
  end
  self:assert_false(holds(driver))
  local c <close> = driver:connect({})
  self:assert_equal("hunter2", native.config.password)
end

function T:test_commit_is_sent_behind_a_statement_that_an_aborted_transaction_refuses()
  local c, native = open()
  c:transaction(function() end)
  self:assert_equal("SELECT 1; COMMIT", native.calls[#native.calls][2])
  c:close()
end

function T:test_a_refused_url_option_value_is_not_repeated()
  local ok, err = pcall(postgresql.parse_url, "postgresql://u@h/d?sslmode=hunter2")
  self:assert_false(ok)
  self:assert_false(tostring(err):find("hunter2", 1, true) ~= nil)
end

function T:test_bad_options_are_refused_before_anything_is_opened()
  for _, options in ipairs({ {}, { user = "u", port = 0 }, { user = "u", bogus = 1 }, { user = "u", tls = "disable" },
    { user = "u", tls = { system_roots = false } }, { user = "u", connect_timeout = -1 }, { user = "u", max_rows = 0 },
    { user = "u", host = "/run/postgresql", tls = true }, { user = "u", parameters = { a = 1 } } }) do
    self:assert_error(function() postgresql.connect(options) end, { class = core.ArgumentError })
  end
end

function T:test_failures_of_the_module_become_the_errors_of_sql()
  local function connecting(failure)
    local ok, err = pcall(open, function(name) if name == "open" then return nil, failure end end)
    self:assert_false(ok)
    return err
  end
  local err = connecting({ kind = "connect", message = "refused" })
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal("unreachable", err.context.reason)
  err = connecting({ kind = "auth", message = "password authentication failed", sqlstate = "28P01" })
  self:assert_true(core.is_instance_of(err, postgresql.AuthenticationError))
  self:assert_equal("rejected", err.context.reason)

  local failure
  local c = open(function(name) if name == "query" then return nil, failure end end)
  failure = { kind = "server", sqlstate = "23505", message = "duplicate key\27[0m", constraint = "u_email" }
  local ok, caught = pcall(c.query, c, "INSERT")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(caught, sql.IntegrityViolationError))
  self:assert_equal("unique", caught.context.kind)
  self:assert_equal("u_email", caught.context.constraint)
  self:assert_nil(caught.message:find("\27", 1, true))
  failure = { kind = "argument", message = "unsupported type inet: cast it with ::text" }
  self:assert_error(function() c:query("SELECT x") end, { class = core.ArgumentError })
  self:assert_false(c:is_closed())
  failure = { kind = "protocol", reason = "max_rows", message = "too many rows" }
  ok, caught = pcall(c.query, c, "SELECT x")
  self:assert_equal("hecate.postgresql.ProtocolViolationError", caught.code)
  self:assert_equal("max_rows", caught.context.reason)
  self:assert_true(c:is_closed())
  self:assert_error(function() c:query("SELECT 1") end, { class = core.StateError })
end

function T:test_a_fatal_server_error_closes_the_connection()
  local c = open(function(name)
    if name == "query" then return nil, { kind = "server", severity = "FATAL", sqlstate = "57P01", message = "bye" } end
  end)
  self:assert_false(pcall(c.query, c, "SELECT 1"))
  self:assert_true(c:is_closed())
end

function T:test_statements_go_through_the_right_protocol()
  local c, native = open()
  for text, expected in pairs({ ["SELECT ';' AS a;  -- done"] = "query", ["SELECT $q$;x$q$"] = "query",
    ["SELECT E'\\';'"] = "query", ["SELECT 1; SELECT 2"] = "batch", ["BEGIN"] = "batch",
    [" /* c; */ savepoint s"] = "batch", ["INSERT INTO t VALUES ('a;b')"] = "query" }) do
    c:query(text)
    self:assert_equal(expected, native.calls[#native.calls][1], text)
  end
  c:close()
end

function T:test_parameters_are_translated_and_written_as_the_module_expects()
  local c, native = open()
  c:query("SELECT ?, ?, ?, ?, ?", { 5, sql.NULL, sql.Decimal("1.5"), { "a,b", 'q"', sql.NULL }, sql.Date(2024, 1, 2) })
  local call = native.calls[#native.calls]
  self:assert_equal("SELECT $1, $2, $3, $4, $5", call[2])
  self:assert_equal(5, call[4])
  self:assert_equal(5, call[3][1])
  self:assert_true(call[3][2] == sql.NULL)
  self:assert_equal("1.5", call[3][3])
  self:assert_equal('{"a,b","q\\"",NULL}', call[3][4])
  self:assert_equal("2024-01-02", call[3][5])
  c:execute("INSERT INTO t VALUES (:a, :a)", { a = "x" })
  self:assert_equal(1, native.calls[#native.calls][4])
  c:query("SELECT $1", { "native" })
  self:assert_equal("native", native.calls[#native.calls][3][1])
  local before = #native.calls
  self:assert_error(function() c:query("SELECT ?", { 1, 2 }) end, { class = core.ArgumentError })
  self:assert_error(function() c:query("SELECT ?", { print }) end, { class = core.ArgumentError })
  self:assert_equal(before, #native.calls)
  c:close()
end

function T:test_a_statement_runs_its_text_until_it_is_closed()
  local c, native = open()
  local statement = c:prepare("SELECT ?::int4")
  statement:query({ 1 })
  self:assert_equal("SELECT $1::int4", native.calls[#native.calls][2])
  statement:close()
  statement:close()
  self:assert_error(function() statement:execute({ 1 }) end, { class = core.StateError })
  self:assert_equal("prepare query", calls(native))
  c:close()
end

function T:test_an_expired_deadline_cancels_the_statement_and_closes()
  local c, native = open(function(name) if name == "query" then return Double.HANG end end)
  local ok, err = pcall(reactor.deadline, 0.05, c.query, c, "SELECT pg_sleep(10)")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
  self:assert_equal(1, native.cancels)
  self:assert_true(c:is_closed())
end

function T:test_cancel_leaves_the_session_usable()
  local hang = true
  local c, native = open(function(name) if name == "query" and hang then return Double.HANG end end)
  reactor.fork(function()
    reactor.sleep(0.02)
    c:cancel()
  end)
  local ok, err = pcall(c.query, c, "SELECT pg_sleep(10)")
  self:assert_false(ok)
  self:assert_equal("57014", err.context.sqlstate)
  self:assert_equal(1, native.cancels)
  hang = false
  c:query("SELECT 1")
  c:close()
  self:assert_false(c:cancel())
end

function T:test_ping_and_reset()
  local notices = {}
  local c, native
  c, native = open(function(name, text)
    if name == "batch" and text:find("^ROLLBACK") then native.emit({ kind = "notice", message = "no transaction" }) end
  end, { on_notice = function(n) notices[#notices + 1] = n end })
  self:assert_true(c:ping())
  c:reset()
  -- one batch, so one round trip: the rollback first, as an aborted transaction accepts nothing else
  self:assert_equal("ping batch", "ping " .. calls(native, 2))
  self:assert_match("^ROLLBACK; RESET ALL;", native.calls[2][2])
  self:assert_nil(native.calls[2][2]:find("DEALLOCATE", 1, true))
  self:assert_equal(0, #notices)
  c:close()
  self:assert_false(c:ping())
end

function T:test_copy_from_buffers_the_chunks_and_aborts_when_the_source_fails()
  local c, native = open(function(name) if name == "copy_in_finish" then return 2 end end)
  self:assert_equal(2, c:copy_from("COPY t FROM STDIN", { "1\n", "2\n" }))
  self:assert_equal("copy_in_start copy_in_send copy_in_finish", calls(native))
  self:assert_equal("1\n2\n", native.calls[2][2])
  local from, boom = #native.calls + 1, core.Error("source broke")
  local ok, err = pcall(c.copy_from, c, "COPY t FROM STDIN", function() error(boom, 0) end)
  self:assert_false(ok)
  self:assert_true(err == boom)
  self:assert_equal("copy_in_start copy_in_abort", calls(native, from))
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_copy_to_gives_the_chunks_and_survives_a_failing_sink()
  local chunks
  local c = open(function(name)
    if name == "copy_out_read" then return table.remove(chunks, 1) or false end
  end)
  chunks = { "a\n", "b\n" }
  local rows, list = c:copy_to("COPY t TO STDOUT")
  self:assert_equal(2, rows)
  self:assert_equal("b\n", assert(list)[2])
  chunks = { "a\n", "b\n" }
  local boom, seen = core.Error("sink broke"), 0
  local ok, err = pcall(c.copy_to, c, "COPY t TO STDOUT", function() seen = seen + 1 error(boom, 0) end)
  self:assert_false(ok)
  self:assert_true(err == boom)
  self:assert_equal(1, seen)
  self:assert_equal(0, #chunks)
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_a_pipeline_reports_each_result()
  local c = open(function(name)
    if name == "pipeline" then
      return { { result = Double.result({ "a" }, { { 1 } }) }, { error = { kind = "server", sqlstate = "22012", message = "x" } } }
    end
  end)
  local results = c:pipeline(function(p)
    p:query("SELECT ?", { 1 })
    p:query("SELECT ?", { { print } })
    p:query("SELECT 1/0")
  end)
  self:assert_equal(1, results[1]:scalar())
  self:assert_true(core.is_instance_of(results[2], core.ArgumentError))
  self:assert_true(core.is_instance_of(results[3], sql.DatabaseError))
  self:assert_equal(0, #c:pipeline(function() end))
  c:close()
end

local function notification(payload) return { kind = "notification", pid = 5, channel = "jobs", payload = payload } end

function T:test_notifications_are_queued_bounded_and_read_only()
  local records = {}
  local logger = { log = function(_, severity, message, fields) records[#records + 1] = { severity, message, fields } end }
  local c, native = open(nil, { max_queued_notifications = 1, logger = logger, instrumentation = false })
  native.emit(notification("secret-1"), notification("secret-2"), notification("secret-3"))
  c:query("SELECT 1")
  self:assert_equal(1, #records)
  self:assert_equal("postgresql.notification_dropped", records[1][2])
  self:assert_equal(1, records[1][3].dropped)
  local n = assert(c:next_notification())
  self:assert_true(core.is_instance_of(n, postgresql.Notification))
  self:assert_equal("secret-3", n.payload)
  self:assert_false(pcall(function() n.channel = "other" end))
  c:close()
end

function T:test_next_notification_waits_and_a_cancelled_wait_loses_nothing()
  local c, native = open()
  self:assert_false(pcall(reactor.deadline, 0.02, c.next_notification, c))
  self:assert_false(c:is_closed())
  reactor.fork(function()
    reactor.sleep(0.02)
    native.emit(notification("late"))
  end)
  self:assert_equal("late", assert(c:next_notification()).payload)
  reactor.fork(function()
    reactor.sleep(0.02)
    native.emit({ kind = "closed" })
  end)
  self:assert_error(function() c:next_notification() end, { class = sql.ConnectionError })
  self:assert_true(c:is_closed())
  self:assert_nil(c:next_notification())
end

function T:test_a_callback_cannot_use_its_connection()
  local c, native, failure
  c, native = open(nil, { on_notification = function() failure = select(2, pcall(c.query, c, "SELECT 2")) end })
  native.emit(notification("x"))
  reactor.deadline(1, c.query, c, "SELECT 1")
  self:assert_true(core.is_instance_of(failure, core.StateError))
  c:query("SELECT 3")
  c:close()
end

function T:test_a_copy_source_or_sink_cannot_use_its_connection()
  local chunks = { "a\n" }
  local c = open(function(name)
    if name == "copy_out_read" then return table.remove(chunks, 1) or false end
  end)
  local function use() c:query("SELECT 1") end
  local ok, failure = pcall(reactor.deadline, 1, c.copy_from, c, "COPY t FROM STDIN", use)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(failure, core.StateError))
  ok, failure = pcall(reactor.deadline, 1, c.copy_to, c, "COPY t TO STDOUT", use)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(failure, core.StateError))
  self:assert_false(c:is_closed())
  c:query("SELECT 2")
  c:close()
end

function T:test_callbacks_get_notifications_and_safe_notices()
  local got, notices = {}, {}
  local c, native = open(nil, { on_notification = function(n) got[#got + 1] = n end,
    on_notice = function(n) notices[#notices + 1] = n end })
  native.emit(notification("x"), { kind = "notice", severity = "WARNING", sqlstate = "01000", message = "a\27b" })
  c:query("SELECT 1")
  self:assert_equal("x", got[1].payload)
  self:assert_true(core.is_instance_of(notices[1], postgresql.Notice))
  self:assert_equal("ab", notices[1].message)
  self:assert_false(pcall(function() notices[1].message = "other" end))
  c:close()
end

local function capture(fn)
  local sink = log.MemorySink()
  log.set_default(log.Logger({ sinks = { sink }, severity = "debug" }))
  local ok, failure = pcall(fn, sink)
  log.set_default(nil)
  if not ok then error(failure, 0) end
end

local function statements(sink)
  local seen = {}
  for _, record in ipairs(sink:records()) do
    if record.message == "sql.query" then seen[#seen + 1] = record.fields.statement end
  end
  return table.concat(seen, "|")
end

function T:test_each_statement_is_logged_through_the_default_logger_without_its_parameters()
  capture(function(sink)
    local c = open()
    c:query("SELECT ?", { "s3cret" })
    c:transaction(function() c:execute("DELETE FROM t") end)
    local statement = c:prepare("SELECT ?")
    statement:execute({ "s3cret" })
    self:assert_match("^SELECT [$?]1?|BEGIN|DELETE FROM t|COMMIT|SELECT [$?]1?$", statements(sink))
    for _, record in ipairs(sink:records()) do
      for _, value in pairs(record.fields) do self:assert_not_equal("s3cret", value) end
    end
    c:close()
  end)
end

function T:test_the_instrumentation_option_replaces_the_default_or_turns_it_off()
  capture(function(sink)
    local mine = sql.Instrumentation()
    local c = open(nil, { instrumentation = mine })
    c:query("SELECT 1")
    self:assert_equal(1, mine:stats().count)
    c:close()
    local silent = open(nil, { instrumentation = false })
    silent:query("SELECT 1")
    silent:close()
    self:assert_equal("", statements(sink))
  end)
end

function T:test_a_logger_given_to_the_connection_receives_the_statements()
  local sink = log.MemorySink()
  local c = open(nil, { logger = log.Logger({ sinks = { sink }, severity = "debug" }) })
  c:query("SELECT 1")
  self:assert_equal("SELECT 1", statements(sink))
  c:close()
end

function T:test_a_bad_instrumentation_option_is_refused()
  self:assert_error(function() open(nil, { instrumentation = true }) end, { class = core.ArgumentError })
end

function T:test_a_wait_queued_behind_a_reset_still_gets_the_next_notification()
  local c, native = open(function(name) if name == "query" then return Double.HANG end end)
  local received
  reactor.scope(function(scope)
    scope:fork(function() pcall(c.query, c, "SELECT 1") end)
    reactor.sleep(0.02)
    scope:fork(function() c:reset() end)
    reactor.sleep(0.02)
    scope:fork(function() received = select(2, pcall(reactor.deadline, 1, c.next_notification, c)) end)
    reactor.sleep(0.02)
    c:cancel()
    reactor.sleep(0.05)
    native.emit(notification("after"))
  end)
  self:assert_equal("after", received.payload)
  c:close()
end

function T:test_events_are_kept_when_the_wait_for_their_wake_byte_is_cancelled()
  local c, native = open()
  -- queued without the byte that announces them, as when it is still on its way
  native.queued = { notification("kept") }
  self:assert_false(pcall(reactor.deadline, 0.05, c.query, c, "SELECT 1"))
  self:assert_false(c:is_closed())
  self:assert_equal("kept", assert(c:next_notification()).payload)
  c:close()
end

function T:test_a_text_that_cannot_be_sent_is_an_argument_error_and_the_session_stays()
  local c, native = open()
  for _, text in ipairs({ "SELECT '\255'", "SELECT 1\0" }) do
    local calls_of = {
      function() c:query(text) end, function() c:query(text, { 1 }) end, function() c:prepare(text) end,
      function() c:copy_from(text, {}) end, function() c:copy_to(text) end,
      function() c:pipeline(function(p) p:query(text) end) end,
    }
    for _, call in ipairs(calls_of) do self:assert_error(call, { class = core.ArgumentError }) end
  end
  self:assert_false(c:is_closed())
  self:assert_equal("", calls(native))
  c:close()
  for _, key in ipairs({ "host", "user", "database", "application_name" }) do
    self:assert_error(function() open(nil, { [key] = "a\255" }) end, { class = core.ArgumentError })
  end
end

function T:test_the_header_option_of_copy_to_in_its_other_spellings()
  local function rows(options)
    local sent = false
    local c = open(function(name)
      if name == "copy_out_read" and not sent then sent = true return "a\n" end
    end)
    local count = c:copy_to("COPY t TO STDOUT " .. options)
    c:close()
    return count
  end
  for _, options in ipairs({ "(HEADER 0)", "(HEADER 'false')", "(HEADER 'off', DELIMITER 'x')" }) do
    self:assert_equal(1, rows(options), options)
  end
  for _, options in ipairs({ "(HEADER 1)", "(HEADER 'true')", "(DELIMITER ';', HEADER)" }) do
    self:assert_equal(0, rows(options), options)
  end
end

return core.finalise(T)
