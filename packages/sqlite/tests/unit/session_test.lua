---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The Lua layer over a double of the native module (needs no Rust): options, parameters, calls, errors, cancellation,
-- serialisation of the calls of one connection.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")
local log = require("hecate.log")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local Double = dofile(here:match("^(.*)/[^/]*$") .. "/double.lua")
local T = test.Case("SqliteSessionTest")

local function open(respond, extra)
  local native = Double.new(respond)
  local options = { native = native }
  for key, value in pairs(extra or {}) do options[key] = value end
  return sqlite.connect(options), native
end

function T:test_the_options_become_the_configuration_of_the_module()
  local c, native = open(nil, { path = "/tmp/x.db", busy_timeout = 10, max_rows = 7, statement_cache_size = 0,
    foreign_keys = false, journal_mode = "DELETE" })
  local config = native.config
  self:assert_equal("/tmp/x.db", config.path)
  self:assert_equal(10, config.busy_timeout)
  self:assert_equal(7, config.max_rows)
  self:assert_equal(0, config.statement_cache_size)
  self:assert_equal(false, config.foreign_keys)
  self:assert_equal("DELETE", config.journal_mode)
  self:assert_true(native.constructors.null == sql.NULL)
  self:assert_equal("3.50.0", c:server_version())
  self:assert_equal("3.50.0", c:descriptor().version)
  c:close()
end

function T:test_a_file_database_gets_wal_unless_it_is_in_memory_or_read_only()
  for _, case in ipairs({ { { path = "a.db" }, "wal" }, { { path = ":memory:" }, nil }, { {}, nil },
    { { path = "a.db", readonly = true }, nil } }) do
    local c, native = open(nil, case[1])
    self:assert_equal(case[2], native.config.journal_mode)
    c:close()
  end
end

function T:test_bad_options_are_refused_before_anything_is_opened()
  for _, options in ipairs({ { max_rows = 0 }, { busy_timeout = -1 }, { busy_timeout = 2147483648 }, { statement_cache_size = 1.5 }, { journal_mode = "x; DROP" },
    { connect_timeout = -1 }, { nope = true }, { readonly = "yes" }, { path = 3 }, { foreign_keys = 1 } }) do
    local native = Double.new()
    options.native = native
    self:assert_error(function() sqlite.connect(options) end, { class = core.ArgumentError })
  end
end

function T:test_refused_option_values_are_not_repeated_in_the_message()
  local canary = "CANARY-value"
  for _, attempt in ipairs({
    function() sqlite.connect({ native = Double.new(), journal_mode = canary }) end,
    function() sqlite.parse_url(canary .. "://h/d") end,
    function()
      local c = open()
      local closer <close> = c
      local wrong = { isolation = canary } ---@type any
      c:transaction(function() end, wrong)
    end,
  }) do
    local err = self:assert_error(attempt, { class = core.ArgumentError })
    self:assert_false(tostring(err):lower():find("canary", 1, true) ~= nil, tostring(err))
  end
end

function T:test_a_url_gives_the_options()
  local o = sqlite.parse_url("sqlite:///tmp/a.db?readonly=true&busy_timeout=20&max_rows=5&statement_cache_size=0&foreign_keys=0&journal_mode=delete")
  self:assert_equal("/tmp/a.db", o.path)
  self:assert_equal(true, o.readonly)
  self:assert_equal(20, o.busy_timeout)
  self:assert_equal(5, o.max_rows)
  self:assert_equal(0, o.statement_cache_size)
  self:assert_equal(false, o.foreign_keys)
  self:assert_equal("delete", o.journal_mode)
  self:assert_equal(":memory:", sqlite.parse_url("sqlite://:memory:").path)
  self:assert_equal(":memory:", sqlite.parse_url(":memory:").path)
  for _, url in ipairs({ "postgres://u@h/d", "sqlite://:memory:?unknown=1", "sqlite://:memory:?readonly=maybe",
    "sqlite://:memory:?max_rows=x" }) do
    self:assert_error(function() sqlite.parse_url(url) end, { class = core.ArgumentError })
  end
end

function T:test_parameters_are_bound_in_the_order_of_the_placeholders()
  local c, native = open()
  c:query("SELECT :b, :a", { a = "x", b = sql.NULL })
  local call = native.calls[#native.calls]
  self:assert_equal("SELECT ?, ?", call[2])
  self:assert_true(call[3][1] == sql.NULL)
  self:assert_equal("x", call[3][2])
  self:assert_equal(2, call[4])
  c:close()
end

function T:test_a_statement_without_parameters_is_sent_as_written()
  local c, native = open()
  c:query("SELECT '?' -- why? :no")
  self:assert_equal("SELECT '?' -- why? :no", native.calls[#native.calls][2])
  c:close()
end

function T:test_a_result_keeps_its_counts()
  local c = open(function(name)
    if name == "query" then return Double.result({ "a" }, { { 1 } }, 3, 9) end
  end)
  local result = c:query("SELECT 1 AS a")
  self:assert_equal(1, result:first().a)
  self:assert_equal(3, result:affected())
  self:assert_equal(9, result:last_insert_id())
  c:close()
end

function T:test_an_error_keeps_the_connection_and_a_lost_worker_closes_it()
  local failure = { kind = "server", number = 2067, message = "UNIQUE constraint failed: t.name" }
  local c = open(function(name) if name == "query" then return nil, failure end end)
  local ok, err = pcall(c.query, c, "INSERT")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.IntegrityViolationError))
  self:assert_equal("unique", err.context.kind)
  self:assert_equal(2067, err.context.native_code)
  self:assert_false(c:is_closed())
  failure = { kind = "closed", message = "internal error" }
  ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_true(not ok and core.is_instance_of(err, sql.ConnectionError))
  self:assert_true(c:is_closed())
end

function T:test_the_result_codes_map_to_the_shared_hierarchy()
  local cases = { { 787, sql.IntegrityViolationError, "foreign_key" }, { 1299, sql.IntegrityViolationError, "not_null" },
    { 275, sql.IntegrityViolationError, "check" }, { 1555, sql.IntegrityViolationError, "unique" },
    { 19, sql.IntegrityViolationError }, { 5, sql.SerializationFailureError }, { 6, sql.SerializationFailureError },
    { 261, sql.SerializationFailureError }, { 14, sql.ConnectionError }, { 26, sql.ConnectionError }, { 9, sql.DatabaseError },
    { 1, sql.DatabaseError } }
  for _, case in ipairs(cases) do
    local c = open(function(name)
      if name == "query" then return nil, { kind = "server", number = case[1], message = "text" } end
    end)
    local err = self:assert_error(function() c:query("SELECT 1") end, { class = case[2] })
    self:assert_equal(case[3], err.context.kind, tostring(case[1]))
    c:close()
  end
  local syntax = open(function(name)
    if name == "query" then return nil, { kind = "server", number = 1, message = 'near "SELEKT": syntax error' } end
  end)
  self:assert_error(function() syntax:query("SELEKT") end, { class = sql.SyntaxError })
  syntax:close()
end

function T:test_a_limit_failure_leaves_the_connection_usable()
  local c = open(function(name)
    if name == "query" then return nil, { kind = "limit", message = "the result has more rows than max_rows", reason = "max_rows" } end
  end)
  local err = self:assert_error(function() c:query("SELECT 1") end, { class = sql.DatabaseError, pattern = "max_rows" })
  self:assert_equal("max_rows", err.context.reason)
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_a_failure_to_open_is_a_connection_error()
  local err = self:assert_error(function()
    open(function(name)
      if name == "open" then return nil, { kind = "connect", number = 14, reason = "unreachable", message = "unable to open database file" } end
    end)
  end, { class = sql.ConnectionError })
  self:assert_equal(14, err.context.native_code)
end

function T:test_messages_are_cleaned()
  local c = open(function(name)
    if name == "query" then return nil, { kind = "server", number = 1, message = "bad\n\0text" .. ("x"):rep(600) } end
  end)
  local err = self:assert_error(function() c:query("SELECT 1") end)
  self:assert_true(#tostring(err.message) < 600)
  self:assert_false(tostring(err.message):find("[%c]") ~= nil)
  c:close()
end

function T:test_an_expired_call_interrupts_the_statement_and_closes_the_connection()
  local c, native = open(function(name) if name == "query" then return Double.HANG end end)
  local ok, err = pcall(reactor.deadline, 0.05, function() return c:query("SELECT 1") end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
  self:assert_equal(1, native.cancels)
  self:assert_true(c:is_closed())
  self:assert_equal(1, native.closed)
end

function T:test_closing_twice_and_using_a_closed_connection()
  local c, native = open()
  c:close()
  c:close()
  self:assert_equal(1, native.closed)
  self:assert_true(c:is_closed())
  self:assert_false(c:ping())
  self:assert_error(function() c:query("SELECT 1") end, { class = core.StateError })
  self:assert_error(function() c:prepare("SELECT 1") end, { class = core.StateError })
  self:assert_error(function() c:reset() end, { class = core.StateError })
end

function T:test_a_connection_that_is_dropped_closes_its_handle()
  local native = Double.new()
  do
    local c = sqlite.connect({ native = native })
    self:assert_not_nil(c)
  end
  collectgarbage()
  collectgarbage()
  self:assert_equal(1, native.closed)
end

function T:test_the_calls_of_one_connection_are_serialised()
  local active, most, calls = 0, 0, 0
  local c = open(function(name)
    if name == "query" then
      active, calls = active + 1, calls + 1
      most = math.max(most, active)
      active = active - 1
    end
  end)
  local function work() for _ = 1, 3 do c:query("SELECT 1") reactor.sleep(0) end end
  reactor.join(reactor.fork(work), reactor.fork(work))
  self:assert_equal(6, calls)
  self:assert_equal(1, most)
  c:close()
end

function T:test_one_call_holds_the_connection_until_its_result_is_taken()
  local c, native = open(function(name) if name == "query" then return Double.HANG end end)
  local first = reactor.fork(function() return pcall(c.query, c, "SELECT 1") end)
  reactor.sleep(0.01)
  local second = reactor.fork(function() return pcall(c.query, c, "SELECT 2") end)
  reactor.sleep(0.01)
  self:assert_equal(1, #native.calls) -- the second call waits for the lock: the module would refuse it
  c:close()
  reactor.join(first, second)
end

function T:test_reset_asks_the_module_to_roll_back_and_keeps_the_connection()
  local c, native = open()
  c:reset()
  self:assert_equal("reset", native.calls[#native.calls][1])
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_a_prepared_statement_holds_its_text_and_refuses_use_after_close()
  local c, native = open()
  local statement = c:prepare("SELECT ?")
  self:assert_equal("prepare", native.calls[1][1])
  self:assert_equal("SELECT ?", native.calls[1][2])
  statement:execute({ 1 })
  self:assert_equal("SELECT ?", native.calls[2][2])
  statement:close()
  statement:close()
  self:assert_error(function() statement:execute({ 1 }) end, { class = core.StateError })
  c:close()
end

function T:test_transaction_options_that_sqlite_cannot_honour_are_refused()
  local c = open()
  self:assert_error(function() c:transaction(function() end, { isolation = "read committed" }) end, { class = core.ArgumentError })
  self:assert_error(function() c:transaction(function() end, { read_only = true }) end, { class = core.ArgumentError })
  c:transaction(function() end, { isolation = "serializable" })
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
    self:assert_equal("SELECT ?|BEGIN|DELETE FROM t|COMMIT|SELECT ?", statements(sink))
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

function T:test_a_bad_instrumentation_option_is_refused_before_anything_is_opened()
  self:assert_error(function() open(nil, { instrumentation = true }) end, { class = core.ArgumentError })
end

return T
