---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The Lua layer over a double of the native module: options, parameters, calls, errors, cancellation.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local log = require("hecate.log")
local mysql = require("hecate.mysql")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local Double = dofile(here:match("^(.*)/[^/]*$") .. "/double.lua")
local T = test.Case("MysqlSessionTest")

local function open(respond, extra)
  local native = Double.new(respond)
  local options = { user = "bob", native = native }
  for key, value in pairs(extra or {}) do options[key] = value end
  return mysql.connect(options), native
end

-- The conformance suite leaves some connections lent to a pool it closes: they are closed after each test.
local opened = {}
local Tracked = core.class("TrackedDriver", nil, { implements = { sql.Driver } })
function Tracked:connect(target)
  local connection = mysql.Driver({ native = Double.new() }):connect(target)
  opened[#opened + 1] = connection
  return connection
end
function Tracked:descriptor() return mysql.Driver():descriptor() end
core.finalise(Tracked)

sql.conformance.add(T, { make_driver = function() return Tracked() end, target = "mysql://bob@localhost/app" })

function T:tear_down()
  for _, connection in ipairs(opened) do connection:close() end
  opened = {}
end

function T:test_the_options_become_the_configuration_of_the_module()
  local c, native = open(nil, { password = "secret", tls = { ca_pem = "-----BEGIN CERTIFICATE-----" }, database = "app" })
  local config = native.config
  self:assert_equal("localhost", config.host)
  self:assert_equal(3306, config.port)
  self:assert_equal("require", config.tls)
  self:assert_equal("-----BEGIN CERTIFICATE-----", config.ca_pem)
  self:assert_equal("app", config.database)
  self:assert_equal(100, config.statement_cache_size)
  self:assert_equal("8.4.3", c:server_version())
  self:assert_equal(7, c:connection_id())
  self:assert_false(c:is_secure())
  c:close()
end

function T:test_tls_is_required_by_default_for_a_host_that_is_not_local()
  for host, expected in pairs({ ["db.example.org"] = "require", ["10.0.0.5"] = "require", ["127.example.org"] = "require",
    localhost = "prefer", ["127.1.2.3"] = "prefer", ["::1"] = "prefer", ["/run/mysqld/mysqld.sock"] = "disable" }) do
    local c, native = open(nil, { host = host })
    self:assert_equal(expected, native.config.tls, host)
    c:close()
  end
end

function T:test_unverified_tls_is_refused_for_a_host_that_is_not_local()
  self:assert_error(function() open(nil, { host = "db.example.org", tls = "prefer" }) end, { class = core.ArgumentError })
end

function T:test_bad_options_are_refused_before_anything_is_opened()
  for _, options in ipairs({ { user = "" }, { port = 0 }, { tls = "yes" }, { tls = { insecure = "x" } }, { max_rows = 0 },
    { connect_timeout = -1 }, { nope = true }, { statement_cache_size = 1.5 } }) do
    self:assert_error(function() open(nil, options) end, { class = core.ArgumentError })
  end
end

function T:test_a_url_gives_the_options()
  local o = mysql.parse_url("mysql://bob:p%40ss@db.example:6543/app?tls=true&connect_timeout=2.5")
  self:assert_equal("p@ss", o.password)
  self:assert_equal(6543, o.port)
  self:assert_equal(true, o.tls)
  self:assert_equal(2.5, o.connect_timeout)
  self:assert_equal(false, mysql.parse_url("mariadb://u@h/d?tls=false").tls)
  for _, url in ipairs({ "postgres://u@h/d", "mysql://u@h/d?tls=bogus", "mysql://u@h/d?unknown=1",
    "mysql://u@h/d?connect_timeout=inf" }) do
    self:assert_error(function() mysql.parse_url(url) end, { class = core.ArgumentError })
  end
end

function T:test_the_values_the_module_builds()
  local c, native = open()
  local build = native.constructors
  self:assert_true(build.null == sql.NULL)
  self:assert_equal("2024-02-29", tostring(build.date(2024, 2, 29)))
  self:assert_equal("2024-02-29 01:02:03.500000Z", tostring(build.timestamp(2024, 2, 29, 1, 2, 3.5, 0)))
  self:assert_equal("-1.50", build.decimal("-1.50").text)
  c:close()
end

function T:test_parameters_are_bound_in_the_order_of_the_placeholders()
  local c, native = open()
  c:query("SELECT :b, :a", { a = sql.Decimal("1.50"), b = sql.Date(2024, 1, 2) })
  local call = native.calls[#native.calls]
  self:assert_equal("SELECT ?, ?", call[2])
  self:assert_equal("2024-01-02", call[3][1])
  self:assert_equal("1.50", call[3][2])
  self:assert_equal(2, call[4])
  c:close()
end

function T:test_timestamps_and_nulls_are_written_for_the_server()
  local encode = mysql.codecs.encode
  self:assert_equal("2024-01-02 03:04:05", encode(sql.Timestamp(sql.Date(2024, 1, 2), 3, 4, 5)))
  self:assert_equal("2024-01-02 03:04:05.250000", encode(sql.Timestamp(sql.Date(2024, 1, 2), 3, 4, 5.25)))
  self:assert_equal("2024-01-02 03:04:59.999999", encode(sql.Timestamp(sql.Date(2024, 1, 2), 3, 4, 59.9999999)))
  self:assert_true(encode(sql.NULL) == sql.NULL)
  self:assert_error(function() encode(sql.Timestamp(sql.Date(2024, 1, 2), 3, 4, 5, 60)) end, { class = core.ArgumentError })
  self:assert_error(function() encode({}) end, { class = core.ArgumentError })
end

function T:test_a_wrong_number_of_parameters_is_refused_before_the_call()
  local c, native = open()
  self:assert_error(function() c:query("SELECT ?", { 1, 2 }) end, { class = core.ArgumentError })
  self:assert_equal(0, #native.calls)
  self:assert_false(c:is_closed())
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

function T:test_a_server_error_keeps_the_session_and_a_lost_one_closes_it()
  local failure = { kind = "server", number = 1062, sqlstate = "23000", message = "Duplicate entry 'ada@example.org'" }
  local c = open(function(name) if name == "query" then return nil, failure end end)
  local ok, err = pcall(c.query, c, "INSERT")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.IntegrityViolationError))
  self:assert_equal("unique", err.context.kind)
  self:assert_false(tostring(err):find("ada@", 1, true) ~= nil) -- the value the server quotes is not kept
  self:assert_false(c:is_closed())
  failure = { kind = "closed", message = "gone" }
  ok, err = pcall(c.query, c, "SELECT 1")
  self:assert_true(not ok and core.is_instance_of(err, sql.ConnectionError))
  self:assert_true(c:is_closed())
end

function T:test_a_failed_login_is_an_authentication_error()
  local ok, err = pcall(open, function(name)
    if name == "open" then return nil, { kind = "server", number = 1045, sqlstate = "28000", message = "Access denied" } end
  end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, mysql.AuthenticationError))
end

function T:test_an_expired_call_stops_the_statement_and_closes_the_session()
  local c, native = open(function(name) if name == "query" then return Double.HANG end end)
  local ok, err = pcall(reactor.deadline, 0.05, function() return c:query("SELECT SLEEP(9)") end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
  self:assert_equal(1, native.cancels)
  self:assert_true(c:is_closed())
end

function T:test_an_isolation_level_is_set_before_the_transaction()
  local c, native = open()
  c:transaction(function() end, { isolation = "serializable", read_only = true })
  self:assert_equal("SET TRANSACTION ISOLATION LEVEL SERIALIZABLE, READ ONLY", native.calls[1][2])
  c:close()
end

function T:test_reset_rolls_back_and_releases_in_one_call()
  local c, native = open()
  c:query("SELECT 1")
  c:query("  -- note\n (select 2)")
  c:reset()
  self:assert_equal("batch", native.calls[#native.calls][1])
  self:assert_equal("ROLLBACK; DO RELEASE_ALL_LOCKS()", native.calls[#native.calls][2])
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_a_session_whose_state_changed_is_given_up_at_reset()
  for _, statement in ipairs({ "SET foreign_key_checks = 0", "/* x */ use other", "CALL p()", "SELECT @a := 1",
    "SELECT 1 INTO @a", "CREATE TEMPORARY TABLE t (i INT)", "/*!40000 SET x = 1 */ SELECT 1",
    "BEGIN NOT ATOMIC SET SESSION div_precision_increment = 9; END", "begin /* a */ not atomic set @a = 1; end" }) do
    local c = open()
    c:query(statement)
    self:assert_error(function() c:reset() end, { class = core.StateError })
    self:assert_true(c:is_closed(), statement)
  end
  local c = open()
  c:query("BEGIN")
  c:query("begin work;")
  c:transaction(function() end, { isolation = "serializable" })
  c:reset()
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_a_statement_without_parameters_is_sent_as_written()
  local c, native = open()
  c:query("SELECT 1 # why? :no")
  self:assert_equal("SELECT 1 # why? :no", native.calls[#native.calls][2])
  c:close()
end

function T:test_a_statement_that_is_not_utf8_is_refused_and_keeps_the_session()
  local c, native = open()
  self:assert_error(function() c:query("SELECT '\xe9'") end, { class = core.ArgumentError })
  self:assert_equal(0, #native.calls)
  self:assert_false(c:is_closed())
  c:close()
end

function T:test_a_ca_without_a_certificate_is_refused()
  self:assert_error(function() open(nil, { tls = { ca_pem = "not a pem" } }) end, { class = core.ArgumentError })
end

function T:test_messages_that_quote_a_value_name_the_condition_only()
  for _, number in ipairs({ 1062, 1105, 1231, 1298, 1300, 1367, 1526, 1761, 1762, 1916, 1917, 1918, 3616, 3617 }) do
    local c = open(function(name)
      if name == "query" then return nil, { kind = "server", number = number, sqlstate = "HY000", message = "'4111111111111111'" } end
    end)
    local ok, err = pcall(c.query, c, "SELECT 1")
    self:assert_false(ok)
    self:assert_true(tostring(err):find("4111", 1, true) == nil, tostring(number))
    c:close()
  end
end

function T:test_the_driver_keeps_its_default_password_out_of_its_fields()
  local defaults = { user = "bob", password = "s3cret", native = Double.new(), tls = { key_pem = "k3y" } }
  local driver = mysql.Driver(defaults)
  local seen = {}
  local function walk(value)
    self:assert_true(value ~= "s3cret" and value ~= "k3y")
    if type(value) ~= "table" or seen[value] then return end
    seen[value] = true
    for key, item in next, value do
      walk(key)
      walk(item)
    end
  end
  walk(driver)
  -- the defaults still reach the connections
  defaults.tls = nil
  local c <close> = driver:connect({})
  self:assert_equal("s3cret", defaults.native.config.password)
  self:assert_false(c:is_closed())
end

-- A session whose statement `FAIL` fails with the server error `number`.
local function failing(number, rollback_on_timeout)
  return open(function(name, text)
    if name ~= "query" then return nil end
    if text == "FAIL" then return nil, { kind = "server", number = number, sqlstate = "HY000", message = "no" } end
    if text == "SELECT @@innodb_rollback_on_timeout" then
      return Double.result({ "v" }, { { rollback_on_timeout or 0 } })
    end
  end)
end

local function sent(native)
  local texts = {}
  for i, call in ipairs(native.calls) do texts[i] = call[2] end
  return table.concat(texts, "|")
end

function T:test_a_transaction_the_server_rolled_back_fails_and_runs_nothing_more()
  for _, case in ipairs({ { 1213 }, { 1206 }, { 1020 }, { 1205, 1 } }) do
    local c, native = failing(case[1], case[2])
    local ok, err = pcall(c.transaction, c, function()
      self:assert_false((pcall(c.query, c, "FAIL")))
      self:assert_error(function() c:query("INSERT later") end, { class = sql.TransactionError })
      -- a rollback written by hand does not make the transaction usable again
      c:query("ROLLBACK")
      self:assert_error(function() c:query("INSERT again") end, { class = sql.TransactionError })
    end)
    self:assert_false(ok, tostring(case[1]))
    self:assert_true(core.is_instance_of(err, sql.TransactionError))
    self:assert_true(sent(native):find("INSERT", 1, true) == nil)
    self:assert_true(sent(native):find("COMMIT", 1, true) == nil)
    self:assert_match("|ROLLBACK$", sent(native))
    self:assert_false(c:is_closed())
    c:query("SELECT 1")
    c:transaction(function() c:query("DELETE") end)
    self:assert_match("|BEGIN|DELETE|COMMIT$", sent(native))
    c:close()
  end
end

function T:test_a_rollback_by_the_server_reaches_the_outer_transaction()
  local c, native = failing(1213)
  local ok, err = pcall(c.transaction, c, function()
    local inner_ok, inner = pcall(c.transaction, c, function() c:query("FAIL") end)
    self:assert_false(inner_ok)
    self:assert_true(core.is_instance_of(inner, sql.DeadlockDetectedError))
  end)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.TransactionError))
  self:assert_true(sent(native):find("COMMIT", 1, true) == nil)
  c:close()
end

function T:test_a_failed_statement_that_keeps_the_transaction_lets_it_commit()
  for _, number in ipairs({ 1062, 1205 }) do
    local c, native = failing(number, 0)
    c:transaction(function()
      pcall(c.query, c, "FAIL")
      c:query("DELETE")
    end)
    self:assert_match("|DELETE|COMMIT$", sent(native))
    c:close()
  end
end

function T:test_the_descriptor_follows_the_server()
  for version, expected in pairs({ ["8.4.3"] = { "mysql", false }, ["10.4.1-MariaDB"] = { "mariadb", false },
    ["11.4.2-MariaDB"] = { "mariadb", true } }) do
    local c = open(function(name)
      if name == "open" then return { server_version = version, connection_id = 1, secure = true } end
    end)
    self:assert_equal(expected[1], c:descriptor().dialect)
    self:assert_equal(expected[2], c:descriptor().capabilities.returning)
    c:close()
  end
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

return T
