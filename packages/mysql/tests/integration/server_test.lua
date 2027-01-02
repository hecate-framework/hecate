---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The driver against a real MySQL or MariaDB server. `HECATE_MYSQL_URL` names one (a service container in CI, for example
-- `mysql://root:secret@127.0.0.1:3306/test`); without it the tests are skipped visibly, and they fail when
-- `HECATE_REQUIRE_MYSQL=1`. `HECATE_MYSQL_TLS_URL` and `HECATE_MYSQL_CA_FILE` add the test of verified TLS. Tables are temporary (per session), so a shared server keeps nothing.
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")
local T = test.Case("MysqlServerTest")

local URL = os.getenv("HECATE_MYSQL_URL")

sql.conformance.add(T, { make_driver = function() return mysql.Driver() end, target = URL or "mysql://invalid@127.0.0.1:1/none" })

-- Without a server the conformance tests above would try to connect: replace them by skips.
if not URL then
  for key in pairs(T) do
    if type(key) == "string" and key:find("^test_conformance_") then
      T[key] = function() print("SKIP: no MySQL server (HECATE_MYSQL_URL)") end
    end
  end
end

-- Runs `fn(connection)` on a fresh session.
local function with_server(self, fn)
  if not URL then
    if os.getenv("HECATE_REQUIRE_MYSQL") == "1" then self:fail("no MySQL: set HECATE_MYSQL_URL") end
    print("SKIP: no MySQL server (HECATE_MYSQL_URL)")
    return
  end
  local connection <close> = mysql.connect(URL)
  fn(connection)
end

function T:test_the_session_reports_its_version_and_dialect()
  with_server(self, function(c)
    self:assert_match("^%d+", c:server_version())
    self:assert_true(c:connection_id() > 0)
    self:assert_equal(c:is_mariadb() and "mariadb" or "mysql", c:descriptor().dialect)
  end)
end

function T:test_values_come_back_typed()
  with_server(self, function(c)
    local row = c:query([[SELECT 1 i, 1.5e0 d, CAST(1.50 AS DECIMAL(5,2)) n, TIMESTAMP('2024-02-29 13:14:15.25') t,
      DATE('2024-01-02') day, TIME('-30:00:01') span, NULL nothing, CAST(18446744073709551615 AS UNSIGNED) big, 'é' s]]):first()
    self:assert_equal("integer", math.type(row.i))
    self:assert_equal("float", math.type(row.d))
    self:assert_equal("1.50", tostring(row.n))
    self:assert_equal("2024-02-29 13:14:15.250000Z", tostring(row.t))
    self:assert_equal("2024-01-02", tostring(row.day))
    self:assert_equal("-30:00:01", row.span)
    self:assert_true(row.nothing == sql.NULL)
    self:assert_equal("18446744073709551615", tostring(row.big))
    self:assert_equal("é", row.s)
  end)
end

function T:test_parameters_round_trip()
  with_server(self, function(c)
    local text, bytes = "héllo ' \" \\", "\0\1\255"
    local row = c:query("SELECT ? a, ? b, ? c, ? d, ? e", { -7, text, 2.5, bytes, sql.NULL }):first()
    self:assert_equal(-7, row.a)
    self:assert_equal(text, row.b)
    self:assert_equal(2.5, row.c)
    self:assert_equal(bytes, row.d)
    self:assert_true(row.e == sql.NULL)
  end)
end

function T:test_the_columns_of_a_table_and_a_zero_date()
  with_server(self, function(c)
    c:query("SET SESSION sql_mode = ''")
    c:query("CREATE TEMPORARY TABLE t (id INT UNSIGNED PRIMARY KEY AUTO_INCREMENT, at DATETIME(6), y YEAR, f FLOAT)")
    local inserted = c:query("INSERT INTO t (at, y, f) VALUES (?, ?, ?)",
      { sql.Timestamp(sql.Date(2024, 1, 1), 1, 2, 3.5), 2024, 1.5 })
    self:assert_equal(1, inserted:affected())
    self:assert_equal(1, inserted:last_insert_id())
    c:query("INSERT INTO t (at) VALUES ('0000-00-00')")
    local row = c:query("SELECT * FROM t WHERE id = ?", { 1 }):first()
    self:assert_equal("2024-01-01 01:02:03.500000Z", tostring(row.at))
    self:assert_equal(2024, row.y)
    self:assert_equal(1.5, row.f)
    self:assert_equal("0000-00-00 00:00:00", c:query("SELECT at FROM t WHERE id = 2"):scalar())
    local none = c:query("SELECT * FROM t WHERE id = 99")
    self:assert_equal(0, none:count())
    self:assert_equal("at", none:columns()[2].name)
    self:assert_equal(0, c:query("UPDATE t SET y = y WHERE id = 1"):affected()) -- changed rows, not matched rows
  end)
end

function T:test_the_parameters_are_counted_by_the_server()
  with_server(self, function(c)
    self:assert_error(function() c:query("SELECT ?") end, { class = core.ArgumentError })
    self:assert_equal(1, c:query("SELECT 1 # why?"):scalar())
    self:assert_equal('a " ? :x', c:query([[SELECT "a \" ? :x"]]):scalar())
  end)
end

function T:test_the_types_the_library_names_loosely()
  with_server(self, function(c)
    c:query("CREATE TEMPORARY TABLE t (flag TINYINT(1) UNSIGNED, name VARCHAR(8) COLLATE utf8mb4_bin, raw VARBINARY(8))")
    c:query("INSERT INTO t VALUES (200, 'a', 'b')")
    local result = c:query("SELECT * FROM t WHERE flag = ?", { 200 })
    self:assert_equal(200, result:first().flag)
    local types = {}
    for i, column in ipairs(result:columns()) do types[i] = column.type end
    self:assert_equal("tinyint varchar varbinary", table.concat(types, " "))
  end)
end

function T:test_a_call_returns_its_last_result_set()
  with_server(self, function(c)
    c:query("DROP PROCEDURE IF EXISTS hecate_two_results")
    c:query("DROP PROCEDURE IF EXISTS hecate_no_result")
    c:query([[CREATE PROCEDURE hecate_two_results() BEGIN SELECT 1 AS a; SELECT 2 AS b UNION ALL SELECT 3; END]])
    c:query("CREATE PROCEDURE hecate_no_result() BEGIN DO 1; END")
    local last = c:query("CALL hecate_two_results()")
    self:assert_equal("b", last:columns()[1].name)
    self:assert_equal(2, last:count())
    self:assert_equal(2, last:first().b)
    self:assert_equal(0, c:query("CALL hecate_no_result()"):count())
    self:assert_equal(1, c:query("SELECT 1"):scalar())
    c:query("DROP PROCEDURE hecate_two_results")
    c:query("DROP PROCEDURE hecate_no_result")
  end)
end

function T:test_one_statement_per_call()
  with_server(self, function(c)
    local ok, err = pcall(c.query, c, "SELECT 1; SELECT 2")
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, sql.SyntaxError))
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end)
end

function T:test_the_sql_mode_of_the_server_is_kept()
  with_server(self, function(c)
    self:assert_equal(c:query("SELECT @@GLOBAL.sql_mode"):scalar(), c:query("SELECT @@SESSION.sql_mode"):scalar())
  end)
end

function T:test_transactions_and_savepoints_roll_back()
  with_server(self, function(c)
    c:query("CREATE TEMPORARY TABLE t (id INT PRIMARY KEY) ENGINE=InnoDB")
    c:transaction(function()
      c:query("INSERT INTO t VALUES (1)")
      pcall(c.transaction, c, function()
        c:query("INSERT INTO t VALUES (2)")
        error("undo", 0)
      end)
    end)
    self:assert_equal(1, c:query("SELECT COUNT(*) FROM t"):scalar())
  end)
end

function T:test_reset_frees_a_clean_session_and_gives_up_a_changed_one()
  with_server(self, function(c)
    local other <close> = mysql.connect(URL)
    c:query("BEGIN")
    self:assert_equal(1, c:query("SELECT GET_LOCK('hecate_reset', 0)"):scalar())
    c:reset()
    self:assert_equal(1, other:query("SELECT GET_LOCK('hecate_reset', 0)"):scalar())
    c:query("SET @hecate = 1")
    self:assert_error(function() c:reset() end, { class = core.StateError })
    self:assert_true(c:is_closed())
  end)
end

function T:test_a_compound_statement_gives_the_session_up_at_reset()
  with_server(self, function(c)
    if not c:is_mariadb() then return end -- `BEGIN NOT ATOMIC` is MariaDB's
    c:query("BEGIN NOT ATOMIC SET SESSION div_precision_increment = 9; END")
    self:assert_error(function() c:reset() end, { class = core.StateError })
    self:assert_true(c:is_closed())
  end)
end

function T:test_a_caught_deadlock_fails_the_transaction()
  with_server(self, function(c)
    local other <close> = mysql.connect(URL)
    local accounts, journal = "hecate_deadlock_" .. c:connection_id(), "hecate_journal_" .. c:connection_id()
    c:query(("CREATE TABLE %s (id INT PRIMARY KEY, v INT) ENGINE=InnoDB"):format(accounts))
    c:query(("CREATE TABLE %s (v INT) ENGINE=InnoDB"):format(journal))
    local ok, failure = pcall(function()
      c:query(("INSERT INTO %s VALUES (1,0),(2,0),(3,0),(4,0),(5,0)"):format(accounts))
      other:query("BEGIN")
      -- the other session changes more rows, so the server gives up ours
      other:query(("UPDATE %s SET v = 2 WHERE id >= 2"):format(accounts))
      local done, err = pcall(c.transaction, c, function()
        c:query(("UPDATE %s SET v = 1 WHERE id = 1"):format(accounts))
        reactor.scope(function(scope)
          scope:fork(function()
            reactor.sleep(0.3)
            other:query(("UPDATE %s SET v = 2 WHERE id = 1"):format(accounts))
          end)
          reactor.sleep(0.1)
          local updated, deadlock = pcall(c.query, c, ("UPDATE %s SET v = 1 WHERE id = 2"):format(accounts))
          self:assert_false(updated)
          self:assert_true(core.is_instance_of(deadlock, sql.DeadlockDetectedError))
        end)
        pcall(c.query, c, ("INSERT INTO %s VALUES (1)"):format(journal))
      end)
      other:query("ROLLBACK")
      self:assert_false(done)
      self:assert_true(core.is_instance_of(err, sql.TransactionError))
      self:assert_equal(0, c:query(("SELECT COUNT(*) FROM %s"):format(journal)):scalar())
    end)
    pcall(other.query, other, "ROLLBACK")
    c:query(("DROP TABLE %s, %s"):format(accounts, journal))
    if not ok then error(failure, 0) end
  end)
end

function T:test_a_lock_wait_timeout_that_keeps_the_transaction_lets_it_commit()
  with_server(self, function(c)
    if c:query("SELECT @@innodb_rollback_on_timeout"):scalar() ~= 0 then return end
    local other <close> = mysql.connect(URL)
    local name = "hecate_wait_" .. c:connection_id()
    c:query(("CREATE TABLE %s (id INT PRIMARY KEY) ENGINE=InnoDB"):format(name))
    local ok, failure = pcall(function()
      c:query("SET SESSION innodb_lock_wait_timeout = 1")
      other:query("BEGIN")
      other:query(("INSERT INTO %s VALUES (1)"):format(name))
      c:transaction(function()
        c:query(("INSERT INTO %s VALUES (2)"):format(name))
        local inserted, err = pcall(c.query, c, ("INSERT INTO %s VALUES (1)"):format(name))
        self:assert_false(inserted)
        self:assert_equal(1205, err.context.native_code or err.native_code)
      end)
      other:query("ROLLBACK")
      self:assert_equal(1, c:query(("SELECT COUNT(*) FROM %s"):format(name)):scalar())
    end)
    pcall(other.query, other, "ROLLBACK")
    c:query(("DROP TABLE %s"):format(name))
    if not ok then error(failure, 0) end
  end)
end

function T:test_a_server_error_carries_its_code()
  with_server(self, function(c)
    local ok, err = pcall(c.query, c, "SELECT * FROM no_such_table_hecate")
    self:assert_false(ok)
    self:assert_equal(1146, err.context.native_code or err.native_code)
  end)
end

function T:test_an_expired_call_stops_the_statement_on_the_server()
  with_server(self, function(c)
    local ok, err = pcall(reactor.deadline, 0.5, function() return c:query("SELECT SLEEP(30) AS hecate_expired") end)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, core.DeadlineExceededError))
    local other <close> = mysql.connect(URL)
    reactor.sleep(0.2)
    self:assert_equal(0, other:query("SELECT COUNT(*) FROM information_schema.processlist WHERE info LIKE ? AND id <> ?",
      { "%AS hecate_expired", other:connection_id() }):scalar())
  end)
end

function T:test_verified_tls()
  local url, ca = os.getenv("HECATE_MYSQL_TLS_URL"), os.getenv("HECATE_MYSQL_CA_FILE")
  if not (url and ca) then
    print("SKIP: no TLS server (HECATE_MYSQL_TLS_URL, HECATE_MYSQL_CA_FILE)")
    return
  end
  local file <close> = assert(io.open(ca, "rb"))
  local pem = file:read("a")
  local c <close> = mysql.connect(url, { tls = { ca_pem = pem } })
  self:assert_true(c:is_secure())
  for reason, tls in pairs({ name_mismatch = { ca_pem = pem, server_name = "other.invalid" }, untrusted_issuer = true }) do
    local ok, err = pcall(mysql.connect, url, { tls = tls })
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, sql.ConnectionError))
    self:assert_equal(reason, err.context.reason)
  end
end

function T:test_many_rows_and_a_limit_on_them()
  with_server(self, function(c)
    local limited <close> = mysql.connect(URL, { max_rows = 2 })
    local ok, err = pcall(limited.query, limited, "SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3")
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(err, mysql.ProtocolViolationError))
    self:assert_true(limited:is_closed())
    self:assert_equal(5000, c:query([[WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1000)
      SELECT i, j FROM n CROSS JOIN (SELECT 1 j UNION ALL SELECT 2 UNION ALL SELECT 3 UNION ALL SELECT 4 UNION ALL SELECT 5) m]]):count())
  end)
end

-- Typed values (OQ-204): a relation built with the definition API, written, read back and queried with trees.
function T:test_typed_values_are_written_and_queried()
  with_server(self, function(c)
    c:query("DROP TABLE IF EXISTS typed_values")
    local query = require("hecate.query")
    local types = query.definition.types
    local column = query.definition.attribute_definition
    c:execute(query.definition.create_relation("typed_values",
      column("id", types.uuid, { not_null = true }), column("day", types.date), column("price", types.decimal(12, 2)),
      column("at", types.timestamp), column("bytes", types.binary), query.definition.primary_key({ "id" })))
    local r = query.relation("typed_values")
    local id = sql.Uuid("12345678-1234-5678-1234-567812345678")
    local day, price = sql.Date(2024, 2, 29), sql.Decimal("1234567.50")
    local at = sql.Timestamp(sql.Date(2024, 2, 29), 13, 14, 15.5)
    c:execute(query.insert(r, { "id", "day", "price", "at", "bytes" })
      :values({ id, day, price, at, "\0\1\255" }))
    local row = c:query(query.from(r):selection(query.conjunction(r.id:equals(id), r.day:equals(day), r.price:equals(price),
      r.at:between(at, at), r.day:in_list({ day }), r.bytes:equals("\0\1\255")))):first()
    self:assert_true(row ~= nil, "no tuple")
    self:assert_equal(tostring(id), tostring(row.id))
    self:assert_equal("2024-02-29", tostring(row.day))
    self:assert_equal("1234567.50", tostring(row.price))
    self:assert_match("^2024%-02%-29 13:14:15%.50*Z?$", tostring(row.at))
    self:assert_equal("\0\1\255", row.bytes)
    c:query("DROP TABLE typed_values")
  end)
end

-- A primary key is named `PRIMARY` by the server, whatever name it was given.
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
      { "hecate_parent", d.primary_key({ "id" }, { name = "hecate_pk" }), "PRIMARY",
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

return T
