---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The driver against a real PostgreSQL server. `HECATE_POSTGRESQL_URL` names one (a service container in CI, for example
-- `postgresql://postgres:postgres@127.0.0.1:5432/postgres`); without it the tests are skipped visibly, and they fail when
-- `HECATE_REQUIRE_POSTGRESQL=1`. Tables are temporary (per session), so a shared server keeps nothing. `HECATE_POSTGRESQL_TLS_URL`
-- (the same server reached with `sslmode=require`) enables the TLS test. `HECATE_POSTGRESQL_CLEARTEXT_URL` names a role
-- with a password whose `pg_hba.conf` method is `password`, over TCP with `sslmode=disable`.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local postgresql = require("hecate.postgresql")
local T = test.Case("PostgresqlServerTest")

local URL = os.getenv("HECATE_POSTGRESQL_URL")

sql.conformance.add(T, { make_driver = function() return postgresql.Driver() end, target = URL or "postgresql://invalid@127.0.0.1:1/none" })

-- Runs `fn(connection)` on a fresh session; returns false (and prints) when no server is configured.
local function with_server(self, fn)
  if not URL then
    if os.getenv("HECATE_REQUIRE_POSTGRESQL") == "1" then self:fail("no PostgreSQL: set HECATE_POSTGRESQL_URL") end
    print("SKIP: no PostgreSQL server (HECATE_POSTGRESQL_URL)")
    return false
  end
  local connection <close> = postgresql.connect(URL)
  fn(connection)
  return true
end

-- Without a server the conformance tests above would try to connect: replace them by skips.
if not URL then
  for key in pairs(T) do
    if type(key) == "string" and key:find("^test_conformance_") then
      T[key] = function() print("SKIP: no PostgreSQL server (HECATE_POSTGRESQL_URL)") end
    end
  end
end

function T:test_the_session_reports_its_version_and_encoding()
  with_server(self, function(c)
    self:assert_match("^%d+", c:server_version())
    self:assert_equal("UTF8", c:query("SHOW client_encoding"):scalar())
    self:assert_equal("on", c:query("SHOW standard_conforming_strings"):scalar())
    self:assert_equal("postgresql", c:descriptor().dialect)
  end)
end

function T:test_every_mapped_type_round_trips_through_parameters()
  with_server(self, function(c)
    local rs = c:query("SELECT ?::int2 a, ?::int4 b, ?::int8 c, ?::float8 d, ?::float4 e, ?::bool f, ?::text g, ?::bytea h,"
      .. " ?::numeric i, ?::date j, ?::timestamptz k, ?::uuid l, ?::jsonb m, ?::int4[] n, ?::text[] o", {
      -7, 123456, math.maxinteger, 2.5, 0.5, true, "héllo ' \" \\", "\0\1\255", sql.Decimal("-12.50"), sql.Date(2024, 2, 29),
      sql.Timestamp(sql.Date(2024, 2, 29), 13, 14, 15.5, 60), sql.Uuid("12345678-1234-5678-1234-567812345678"), '{"a": 1}',
      { 1, 2, sql.NULL }, { "a,b", 'q"uote', "NULL" } })
    local row = rs:first()
    self:assert_equal(-7, row.a)
    self:assert_equal(123456, row.b)
    self:assert_equal(math.maxinteger, row.c)
    self:assert_equal(2.5, row.d)
    self:assert_equal(0.5, row.e)
    self:assert_equal(true, row.f)
    self:assert_equal("héllo ' \" \\", row.g)
    self:assert_equal("\0\1\255", row.h)
    self:assert_equal("-12.50", row.i.text)
    self:assert_equal("2024-02-29", tostring(row.j))
    self:assert_equal(15.5, row.k.second)
    self:assert_equal(2024, row.k.date.year)
    self:assert_equal(12, row.k.hour) -- 13:14 at +01:00, given in UTC
    self:assert_equal(0, row.k.offset)
    self:assert_equal("12345678-1234-5678-1234-567812345678", tostring(row.l))
    self:assert_match('"a": 1', row.m)
    self:assert_true(row.n[3] == sql.NULL)
    self:assert_equal("a,b", row.o[1])
    self:assert_equal("NULL", row.o[3])
  end)
end

function T:test_null_parameters_and_results()
  with_server(self, function(c)
    local row = c:query("SELECT ?::int4 a, NULL::text b", { sql.NULL }):first()
    self:assert_true(row.a == sql.NULL)
    self:assert_true(row.b == sql.NULL)
  end)
end

function T:test_errors_carry_the_sqlstate_and_no_row_data()
  with_server(self, function(c)
    c:execute("CREATE TEMP TABLE users_t (id int PRIMARY KEY, email text UNIQUE NOT NULL)")
    c:execute("INSERT INTO users_t VALUES (?, ?)", { 1, "ada@example.org" })
    local ok, err = pcall(c.execute, c, "INSERT INTO users_t VALUES (?, ?)", { 2, "ada@example.org" })
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, sql.IntegrityViolationError))
    self:assert_equal("23505", err.context.sqlstate)
    self:assert_equal("unique", err.context.kind)
    self:assert_nil(err.message:find("ada@example.org", 1, true))
    local ok2, err2 = pcall(c.query, c, "SELECT ?::int4", { "not a number" })
    self:assert_false(ok2)
    self:assert_equal("22P02", err2.context.sqlstate)
    self:assert_nil(err2.message:find("not a number", 1, true))
    local ok3, err3 = pcall(c.query, c, "SELEC 1")
    self:assert_true(core.is_instance_of(err3, sql.SyntaxError))
    -- the session survived all of it
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end)
end

function T:test_transactions_and_savepoints()
  with_server(self, function(c)
    c:execute("CREATE TEMP TABLE t (n int)")
    c:transaction(function()
      c:execute("INSERT INTO t VALUES (1)")
      pcall(c.transaction, c, function()
        c:execute("INSERT INTO t VALUES (2)")
        error("rollback the savepoint", 0)
      end)
    end)
    self:assert_equal(1, c:query("SELECT count(*) FROM t"):scalar())
    pcall(c.transaction, c, function()
      c:execute("INSERT INTO t VALUES (3)")
      error("rollback", 0)
    end)
    self:assert_equal(1, c:query("SELECT count(*) FROM t"):scalar())
    self:assert_equal(1, c:query("SELECT count(*) FROM t"):scalar())
  end)
end

function T:test_prepared_statements_are_reusable()
  with_server(self, function(c)
    local statement = c:prepare("SELECT ?::int4 + 1 AS n")
    for i = 1, 3 do self:assert_equal(i + 1, statement:query({ i }):scalar()) end
    statement:close()
    self:assert_error(function() c:prepare("SELEC") end, { class = sql.SyntaxError })
  end)
end

function T:test_a_pipeline_recovers_from_an_error_in_the_middle()
  with_server(self, function(c)
    local results = c:pipeline(function(p)
      p:query("SELECT ?::int4 AS a", { 1 })
      p:query("SELECT 1 / ?::int4", { 0 })
      p:query("SELECT ?::int4 AS a", { 3 })
    end)
    self:assert_equal(1, results[1]:scalar())
    self:assert_true(core.is_instance_of(results[2], sql.DatabaseError))
    self:assert_equal("22012", results[2].context.sqlstate)
    self:assert_equal(3, results[3]:scalar())
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end)
end

function T:test_copy_in_and_out()
  with_server(self, function(c)
    c:execute("CREATE TEMP TABLE c (a int, b text)")
    self:assert_equal(3, c:copy_from("COPY c FROM STDIN", { "1\tone\n2\ttwo\n", "3\tthr", "ee\n" }))
    local rows, chunks = c:copy_to("COPY (SELECT * FROM c ORDER BY a) TO STDOUT")
    self:assert_equal(3, rows)
    self:assert_equal("1\tone\n", chunks[1])
    self:assert_equal("3\tthree\n", chunks[3])
  end)
end

function T:test_listen_notify()
  with_server(self, function(c)
    local sender <close> = postgresql.connect(URL)
    c:listen("hecate_test")
    sender:notify("hecate_test", "hello")
    local n = reactor.deadline(5, c.next_notification, c)
    self:assert_equal("hello", n.payload)
    self:assert_equal("hecate_test", n.channel)
    self:assert_equal(sender:backend_pid(), n.pid)
  end)
end

function T:test_cancel_stops_a_running_statement_and_the_session_stays_usable()
  with_server(self, function(c)
    local result
    reactor.scope(function(scope)
      scope:fork(function()
        reactor.sleep(0.2)
        c:cancel()
      end)
      result = select(2, pcall(c.query, c, "SELECT pg_sleep(10)"))
    end)
    self:assert_true(core.is_instance_of(result, sql.DatabaseError))
    self:assert_equal("57014", result.context.sqlstate)
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end)
end

function T:test_an_expired_deadline_stops_the_statement_on_the_server()
  with_server(self, function(c)
    local pid = c:backend_pid()
    local ok, err = pcall(reactor.deadline, 0.3, c.query, c, "SELECT pg_sleep(30)")
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
    local observer <close> = postgresql.connect(URL)
    local running = -1
    for _ = 1, 50 do
      running = observer:query("SELECT count(*) FROM pg_stat_activity WHERE pid = ? AND state = 'active'", { pid }):scalar()
      if running == 0 then break end
      reactor.sleep(0.1)
    end
    self:assert_equal(0, running)
  end)
end

function T:test_reset_restores_the_session_parameters()
  with_server(self, function(c)
    c:execute("SET TimeZone = 'Asia/Tokyo'")
    self:assert_equal("Asia/Tokyo", c:query("SHOW TimeZone"):scalar())
    c:reset()
    self:assert_true(c:query("SHOW TimeZone"):scalar() ~= "Asia/Tokyo")
  end)
end

function T:test_a_numeric_beyond_the_supported_digits_fails_and_is_not_rounded()
  with_server(self, function(c)
    for _, text in ipairs({ "1234567890123456789012345678901234567890", "NaN", "Infinity" }) do
      local ok, err = pcall(c.query, c, "SELECT ?::numeric", { text })
      self:assert_false(ok, text)
      self:assert_true(core.is_instance_of(err, core.ArgumentError), text)
    end
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end)
end

function T:test_a_cached_statement_survives_a_change_of_its_result_type()
  with_server(self, function(c)
    c:execute("CREATE TEMP TABLE w (a int, b int)")
    c:execute("INSERT INTO w VALUES (1, 2)")
    self:assert_equal(2, #c:query("SELECT * FROM w WHERE a = ?", { 1 }):columns())
    c:execute("ALTER TABLE w ADD COLUMN c int")
    self:assert_equal(3, #c:query("SELECT * FROM w WHERE a = ?", { 1 }):columns())
  end)
end

function T:test_a_custom_type_is_still_readable_after_a_reset()
  with_server(self, function(c)
    c:execute("DROP TYPE IF EXISTS hecate_mood")
    c:execute("CREATE TYPE hecate_mood AS ENUM ('calm', 'glad')")
    c:reset()
    self:assert_equal("glad", c:query("SELECT 'glad'::hecate_mood"):scalar())
    c:reset()
    c:execute("DROP TYPE hecate_mood")
    c:execute("CREATE TYPE hecate_mood AS ENUM ('tired')")
    self:assert_equal("tired", c:query("SELECT 'tired'::hecate_mood"):scalar())
    c:execute("DROP TYPE hecate_mood")
  end)
end

-- The server's own rendering (`::text`) is the reference.
function T:test_ranges_and_network_addresses_come_back_as_the_server_writes_them()
  with_server(self, function(c)
    c:execute("SET TimeZone = 'UTC'")
    local values = {
      "int4range(1, 5)", "int4range(NULL, 5)", "int4range(3, NULL)", "'empty'::int4range", "int8range(-9, 9223372036854775000)",
      "numrange(1.50, 2.25, '[]')", "numrange(NULL, NULL)", "daterange('2024-02-28', '2024-03-01')", "daterange('-infinity', 'infinity')",
      "tsrange('2024-01-01 10:00:00', '2024-01-02 10:00:00.5')", "tstzrange('2024-01-01 10:00:00+00', NULL)",
      "int4multirange(int4range(1, 2), int4range(5, 9))", "'{}'::int4multirange",
      "'192.168.1.5'::inet", "'192.168.1.0/24'::inet", "'10.0.0.0/8'::cidr", "'192.168.1.5/32'::cidr", "'::1'::inet",
      "'2001:db8::/32'::cidr", "'::ffff:10.1.2.3'::inet",
    }
    for _, value in ipairs(values) do
      local row = c:query("SELECT " .. value .. " AS v, (" .. value .. ")::text AS t"):first()
      -- `inet::text` writes the mask of a host address too; `inet_out`, which a client sees, leaves it out.
      local expected = row.t
      if value:find("::inet", 1, true) then expected = expected:gsub("/32$", ""):gsub("/128$", "") end
      self:assert_equal(expected, row.v, value)
    end
    local list = c:query("SELECT ARRAY[int4range(1, 2), int4range(3, 4)] AS r, ARRAY['10.0.0.1'::inet] AS a"):first()
    self:assert_equal("[3,4)", list.r[2])
    self:assert_equal("10.0.0.1", list.a[1])
  end)
end

function T:test_copy_to_returns_the_number_of_rows()
  with_server(self, function(c)
    local query = "(SELECT g, E'a\\nb' FROM generate_series(1, %d) g)"
    local function copied(rows, options) return (c:copy_to("COPY " .. query:format(rows) .. " TO STDOUT" .. options, function() end)) end
    for _, rows in ipairs({ 0, 3 }) do
      self:assert_equal(rows, copied(rows, ""))
      self:assert_equal(rows, copied(rows, " WITH (FORMAT csv)"))
      self:assert_equal(rows, copied(rows, " WITH (FORMAT csv, HEADER)"))
      self:assert_equal(rows, copied(rows, " (HEADER true, DELIMITER ';')"))
      self:assert_equal(rows, copied(rows, " CSV HEADER"))
      self:assert_equal(rows, copied(rows, " WITH (FORMAT csv, HEADER false)"))
      self:assert_nil(copied(rows, " WITH (FORMAT binary)"))
    end
    -- The word in the copied query is not the option.
    self:assert_equal(1, (c:copy_to("COPY (SELECT 'header', 'binary') TO STDOUT", function() end)))
  end)
end

function T:test_reset_cleans_a_session_left_in_an_aborted_transaction()
  with_server(self, function(c)
    local LOCKS = "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND pid = pg_backend_pid()"
    c:execute("SET TimeZone = 'Asia/Tokyo'")
    c:execute("CREATE TEMP TABLE left_behind (id int)")
    c:query("SELECT pg_advisory_lock(4711)")
    c:execute("BEGIN")
    self:assert_false(pcall(c.query, c, "SELECT 1 / 0"))
    c:reset()
    self:assert_equal(1, c:query("SELECT 1"):scalar())
    self:assert_true(c:query("SHOW TimeZone"):scalar() ~= "Asia/Tokyo")
    self:assert_equal(0, c:query(LOCKS):scalar())
    self:assert_false(pcall(c.query, c, "SELECT * FROM left_behind"))
    -- the rest of the batch was committed: a later rollback brings nothing back
    c:execute("BEGIN")
    c:execute("ROLLBACK")
    self:assert_true(c:query("SHOW TimeZone"):scalar() ~= "Asia/Tokyo")
  end)
end

function T:test_the_session_continues_after_a_reset()
  with_server(self, function(c)
    self:assert_equal(5, c:query("SELECT ?::int4", { 5 }):scalar())
    c:reset()
    self:assert_equal(6, c:query("SELECT ?::int4", { 6 }):scalar())
  end)
end

function T:test_a_large_result_and_several_statements()
  with_server(self, function(c)
    self:assert_equal(20000, c:query("SELECT g FROM generate_series(1, 20000) g"):count())
    self:assert_equal("3", c:query("SELECT 1; SELECT 2; SELECT 3"):scalar()) -- the simple protocol gives strings
    self:assert_equal(100000, #c:query("SELECT repeat('x', 100000)"):scalar())
  end)
end

function T:test_a_statement_that_a_failed_transaction_blocks_is_reported_and_rolled_back()
  with_server(self, function(c)
    local ok = pcall(c.transaction, c, function()
      pcall(c.query, c, "SELECT 1 / 0")
      c:query("SELECT 1") -- 25P02: the transaction is aborted
    end)
    self:assert_false(ok)
    self:assert_equal(1, c:query("SELECT 1"):scalar()) -- not left in an aborted transaction
  end)
end

function T:test_tls_with_a_server_that_offers_it()
  local url = os.getenv("HECATE_POSTGRESQL_TLS_URL")
  if not url then print("SKIP: HECATE_POSTGRESQL_TLS_URL is not set") return end
  -- `HECATE_POSTGRESQL_CA_FILE`: the private CA of the server certificate, when the system store lacks it
  local overrides
  local ca_file = os.getenv("HECATE_POSTGRESQL_CA_FILE")
  if ca_file then
    local handle = assert(io.open(ca_file, "rb"))
    overrides = { tls = { ca_pem = handle:read("a") } }
    handle:close()
  end
  local c <close> = postgresql.connect(url, overrides)
  self:assert_true(c:is_secure())
  self:assert_equal(1, c:query("SELECT 1"):scalar())
  -- the certificate is verified: without the private authority the server is refused
  if ca_file then
    local ok, err = pcall(postgresql.connect, url)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  end
end

function T:test_closing_during_a_statement_does_not_wait_and_cancels_it()
  with_server(self, function(observer)
    local c = postgresql.connect(URL)
    local pid = c:backend_pid()
    reactor.fork(function() pcall(c.query, c, "SELECT pg_sleep(20)") end)
    reactor.sleep(0.2)
    local started = reactor.now()
    c:close()
    self:assert_true(reactor.now() - started < 0.05)
    reactor.sleep(0.5)
    self:assert_equal(0, observer:query("SELECT count(*) FROM pg_stat_activity WHERE pid = ? AND state = 'active'",
      { pid }):scalar())
  end)
end

function T:test_an_error_does_not_echo_a_text_search_parameter()
  with_server(self, function(c)
    for _, text in ipairs({ "SELECT to_tsquery($1)", "SELECT $1::text::tsvector" }) do
      local ok, err = pcall(c.query, c, text, { "'hunter2 SECRET" })
      self:assert_false(ok)
      self:assert_equal("42601", err.context.sqlstate)
      self:assert_false(tostring(err):find("SECRET", 1, true) ~= nil)
    end
  end)
end

function T:test_copy_through_query_is_refused_and_the_session_continues()
  with_server(self, function(c)
    for _, text in ipairs({ "COPY (SELECT 1) TO STDOUT", "SELECT 1; COPY (SELECT 1) TO STDOUT" }) do
      local ok, err = pcall(c.query, c, text)
      self:assert_false(ok)
      self:assert_true(core.is_instance_of(err, core.ArgumentError))
      self:assert_equal(1, c:query("SELECT 1"):scalar())
    end
  end)
end

function T:test_a_clear_text_password_is_sent_only_when_allowed()
  local url = os.getenv("HECATE_POSTGRESQL_CLEARTEXT_URL")
  if not url then print("SKIP: HECATE_POSTGRESQL_CLEARTEXT_URL is not set") return end
  local ok, err = pcall(postgresql.connect, url)
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, postgresql.AuthenticationError))
  self:assert_equal("cleartext_refused", err.context.reason)
  local c <close> = postgresql.connect(url, { allow_cleartext_auth = true })
  self:assert_equal(1, c:query("SELECT 1"):scalar())
end

-- A server that asks for the clear-text password, as an impersonator would: nothing may follow the startup message.
function T:test_an_impersonator_asking_for_the_password_receives_nothing()
  local net = require("hecate.net")
  local listener <close> = net.listen("127.0.0.1", 0, { family = "inet" })
  local received = {}
  local server = reactor.fork(function()
    local stream <close> = listener:accept()
    local reader = stream:reader()
    local length = string.unpack(">I4", reader:read_exact(4))
    reader:read_exact(length - 4)
    stream:write(string.pack(">c1I4I4", "R", 8, 3))
    while true do
      local ok, data = pcall(stream.read, stream) -- the client may reset instead of closing
      if not ok then return end
      if not data then return end
      received[#received + 1] = data
    end
  end)
  local ok, err = pcall(postgresql.connect, { host = "127.0.0.1", port = listener:local_address().port,
    user = "u", password = "secret", tls = false })
  self:assert_false(ok)
  self:assert_equal("cleartext_refused", err.context.reason)
  server:value()
  self:assert_equal("", table.concat(received))
end

function T:test_copy_with_the_wrong_statement_is_refused_and_the_session_continues()
  with_server(self, function(c)
    c:execute("CREATE TEMP TABLE k (a int)")
    local calls = {
      function() c:copy_from("SELECT 1", {}) end,
      function() c:copy_from("COPY (SELECT 1) TO STDOUT", {}) end,
      function() c:copy_to("SELECT 1") end,
      function() c:copy_to("COPY k FROM STDIN") end,
    }
    for _, call in ipairs(calls) do
      self:assert_error(call, { class = core.ArgumentError })
      self:assert_equal(1, c:query("SELECT 1"):scalar())
    end
    -- comments nest (PostgreSQL documentation, "Lexical Structure")
    self:assert_equal(1, c:copy_from("/* a /* b */ c */ COPY k FROM STDIN", { "1\n" }))
    self:assert_error(function() c:query("/* a /* b */ c */ COPY k TO STDOUT") end, { class = core.ArgumentError })
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end)
end

function T:test_a_transaction_whose_failed_statement_was_caught_does_not_report_success()
  with_server(self, function(c)
    c:execute("CREATE TEMP TABLE kept (n int)")
    local ok, err = pcall(c.transaction, c, function()
      c:execute("INSERT INTO kept VALUES (1)")
      pcall(c.query, c, "SELECT 1 / 0")
    end)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, sql.DatabaseError))
    self:assert_equal("25P02", err.context.sqlstate)
    self:assert_equal(0, c:query("SELECT count(*) FROM kept"):scalar())
    -- the same through a pipeline, whose errors are values
    self:assert_false(pcall(c.transaction, c, function()
      c:execute("INSERT INTO kept VALUES (2)")
      c:pipeline(function(p) p:query("SELECT 1 / 0") end)
    end))
    -- and through a savepoint, which alone is rolled back
    c:transaction(function()
      c:execute("INSERT INTO kept VALUES (3)")
      self:assert_false(pcall(c.transaction, c, function() pcall(c.query, c, "SELECT 1 / 0") end))
    end)
    self:assert_equal(3, c:query("SELECT sum(n) FROM kept"):scalar())
  end)
end

-- Typed values (OQ-204): a relation built with the definition API, written, read back and queried with trees.
function T:test_typed_values_are_written_and_queried()
  with_server(self, function(c)
    c:query("SET search_path TO pg_temp")
    local query = require("hecate.query")
    local types = query.definition.types
    local column = query.definition.attribute_definition
    c:execute(query.definition.create_relation("typed_values",
      column("id", types.uuid, { not_null = true }), column("day", types.date), column("price", types.decimal(12, 2)),
      column("at", types.timestamp), column("bytes", types.binary), column("tags", types.array(types.text)), column("days", types.array(types.date)), query.definition.primary_key({ "id" })))
    local r = query.relation("typed_values")
    local id = sql.Uuid("12345678-1234-5678-1234-567812345678")
    local day, price = sql.Date(2024, 2, 29), sql.Decimal("1234567.50")
    local at = sql.Timestamp(sql.Date(2024, 2, 29), 13, 14, 15.5)
    local tags, days = sql.Array({ 'a,"b"', sql.NULL, "NULL" }), sql.Array({ day })
    c:execute(query.insert(r, { "id", "day", "price", "at", "bytes", "tags", "days" })
      :values({ id, day, price, at, "\0\1\255", tags, days }))
    local row = c:query(query.from(r):selection(query.conjunction(r.id:equals(id), r.day:equals(day), r.price:equals(price),
      r.at:between(at, at), r.day:in_list({ day }), r.bytes:equals("\0\1\255"), r.tags:equals(tags), r.days:equals(days)))):first()
    self:assert_true(row ~= nil, "no tuple")
    self:assert_equal(tostring(id), tostring(row.id))
    self:assert_equal("2024-02-29", tostring(row.day))
    self:assert_equal("1234567.50", tostring(row.price))
    self:assert_match("^2024%-02%-29 13:14:15%.50*Z?$", tostring(row.at))
    self:assert_equal("\0\1\255", row.bytes)
    self:assert_equal(3, #row.tags)
    self:assert_equal('a,"b"', row.tags[1])
    self:assert_true(row.tags[2] == sql.NULL)
    self:assert_true(row.days[1] == day)
  end)
end

-- `add_constraint` and `drop_constraint` (ISO/IEC 9075-2, 11.4): each constraint refuses the tuple while it exists only.
function T:test_constraints_are_added_and_dropped()
  with_server(self, function(c)
    local query = require("hecate.query")
    local d = query.definition
    local column = d.attribute_definition
    local function drop()
      c:execute(d.drop_relation("hecate_child", { if_exists = true }))
      c:execute(d.drop_relation("hecate_parent", { if_exists = true }))
    end
    drop()
    c:execute(d.create_relation("hecate_parent", column("id", d.types.integer, { not_null = true }),
      column("code", d.types.integer)))
    c:execute(d.create_relation("hecate_child", column("parent", d.types.integer), column("size", d.types.integer)))
    c:execute("INSERT INTO hecate_parent (id, code) VALUES (1, 1)")
    local child = query.relation("hecate_child", { attribute_names = { "size" } })
    -- the relation, the constraint, the name to drop it by, and a tuple that it refuses
    local cases = {
      { "hecate_parent", d.primary_key({ "id" }, { name = "hecate_pk" }), "hecate_pk",
        "INSERT INTO hecate_parent (id, code) VALUES (1, 2)" },
      { "hecate_parent", d.unique({ "code" }, { name = "hecate_uq" }), "hecate_uq",
        "INSERT INTO hecate_parent (id, code) VALUES (2, 1)" },
      { "hecate_child", d.foreign_key({ "parent" }, "hecate_parent", { "id" }, { name = "hecate_fk" }), "hecate_fk",
        "INSERT INTO hecate_child (parent, size) VALUES (9, 1)" },
      { "hecate_child", d.check(child.size:greater_than(0), { name = "hecate_ck" }), "hecate_ck",
        "INSERT INTO hecate_child (parent, size) VALUES (NULL, -1)" },
    }
    -- the foreign key refers to the primary key: it is added after it and dropped before it
    for _, case in ipairs(cases) do c:execute(d.alter_relation(case[1], d.add_constraint(case[2]))) end
    for _, case in ipairs(cases) do self:assert_error(function() c:execute(case[4]) end) end
    for index = #cases, 1, -1 do
      local case = cases[index]
      c:execute(d.alter_relation(case[1], d.drop_constraint(case[3])))
      c:execute(case[4])
      c:execute("DELETE FROM hecate_child")
    end
    drop()
  end)
end

return core.finalise(T)
