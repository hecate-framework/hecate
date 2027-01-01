---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The driver over the real native module (SQLite runs in process, so no server is needed): the conformance suite of
-- `hecate.sql` and the behaviour of the dialect. Without the module (`lua tools/run.lua build-native sqlite`) the tests
-- are skipped visibly, and they fail when `HECATE_REQUIRE_SQLITE_MODULE=1` (CI).
-- The same tests run twice (`driver_test.lua`, `worker_test.lua`): with the short reads run on the calling thread (the
-- default) and with every call sent to the worker thread (`inline = false`), which must give the same results.
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

---@param T table  a `hecate.test.Case`
---@param inline boolean
return function(T, inline)
local function connect(target) return sqlite.connect(target, nil, { inline = inline }) end


local AVAILABLE = pcall(core.require_native, "hecate.sqlite.native")

-- The conformance suite leaves some connections lent to a pool it closes: they are closed after each test.
local opened = {}
local Tracked = core.class("TrackedDriver" .. tostring(inline), nil, { implements = { sql.Driver } })
function Tracked:connect(target)
  local connection = sqlite.Driver({ inline = inline }):connect(target)
  opened[#opened + 1] = connection
  return connection
end
function Tracked:descriptor() return sqlite.Driver({ inline = inline }):descriptor() end
core.finalise(Tracked)

sql.conformance.add(T, { make_driver = function() return Tracked() end, target = "sqlite://:memory:" })

if not AVAILABLE then
  for key in pairs(T) do
    if type(key) == "string" and key:find("^test_conformance_") then
      T[key] = function(self)
        if os.getenv("HECATE_REQUIRE_SQLITE_MODULE") == "1" then self:fail("hecate.sqlite.native cannot be loaded") end
        print("SKIP: hecate.sqlite.native is not built")
      end
    end
  end
end

local files = {}

function T:set_up()
  if not AVAILABLE then
    if os.getenv("HECATE_REQUIRE_SQLITE_MODULE") == "1" then self:fail("hecate.sqlite.native cannot be loaded") end
    print("SKIP: hecate.sqlite.native is not built")
    self.skipped = true
    return
  end
  self.db = connect({ path = ":memory:" })
  self.db:execute("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT UNIQUE, n REAL, b BLOB)")
end

function T:tear_down()
  if self.db then self.db:close() end
  for _, connection in ipairs(opened) do connection:close() end
  opened = {}
  for _, file in ipairs(files) do
    for _, suffix in ipairs({ "", "-wal", "-shm", "-journal" }) do os.remove(file .. suffix) end
  end
  files = {}
end

local function temporary()
  local name = os.tmpname()
  files[#files + 1] = name
  return name
end

-- Runs `body` unless the module is missing (the test then passes visibly skipped, see `set_up`).
local function guarded(name, body)
  T[name] = function(self)
    if self.skipped then return end
    return body(self)
  end
end

local function recursive(rows, selection)
  return ("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM r WHERE n < %d) SELECT %s FROM r"):format(rows, selection or "n")
end

guarded("test_descriptor_reports_the_dialect_and_version", function(self)
  local d = self.db:descriptor()
  self:assert_equal("sqlite", d.dialect)
  self:assert_equal("3.55.0", d.version)
  self:assert_true(d.capabilities.savepoints)
  self:assert_equal("sqlite", sqlite.driver():descriptor().dialect)
end)

guarded("test_insert_reports_affected_and_last_insert_id", function(self)
  local rs = self.db:execute("INSERT INTO t (name) VALUES ($1), ($2)", { "a", "b" })
  self:assert_equal(2, rs:affected())
  self:assert_equal(2, rs:last_insert_id())
  self:assert_equal(1, self.db:execute("UPDATE t SET n = 1 WHERE name = 'a'"):affected())
  self:assert_equal(0, self.db:execute("UPDATE t SET n = 1 WHERE name = 'zz'"):affected())
  self:assert_equal(0, self.db:execute("CREATE TABLE u (a)"):affected()) -- not the count of the previous statement
  self:assert_equal(0, self.db:query("SELECT * FROM t"):affected())
end)

guarded("test_returning_gives_rows_and_counts", function(self)
  local rs = self.db:execute("INSERT INTO t (name) VALUES ('a') RETURNING id, name")
  self:assert_equal(1, rs:count())
  self:assert_equal("a", rs:first().name)
  self:assert_equal(1, rs:affected())
end)

guarded("test_query_returns_tuples_by_name_and_position_with_null", function(self)
  self.db:execute("INSERT INTO t (name, n) VALUES ($1, $2)", { "a", 1.5 })
  local rs = self.db:query("SELECT id, name, n, b FROM t")
  local row = rs:first()
  self:assert_equal(1, row.id)
  self:assert_equal("a", row[2])
  self:assert_equal(1.5, row.n)
  self:assert_true(row.b == sql.NULL)
  self:assert_equal("id", rs:columns()[1].name)
  self:assert_equal(4, #rs:columns())
end)

guarded("test_value_types_come_back_typed", function(self)
  local row = self.db:query("SELECT 1 AS i, 1.5 AS r, 'x' AS s, x'00ff' AS b, NULL AS z, 9223372036854775807 AS big, 2.0 AS whole"):first()
  self:assert_equal("integer", math.type(row.i))
  self:assert_equal("float", math.type(row.r))
  self:assert_equal("x", row.s)
  self:assert_equal("\0\255", row.b)
  self:assert_true(row.z == sql.NULL)
  self:assert_equal(math.maxinteger, row.big)
  self:assert_equal("float", math.type(row.whole))
end)

guarded("test_columns_carry_their_declared_type", function(self)
  self.db:execute("CREATE TABLE typed (i INTEGER, v VARCHAR(20), d DATETIME, n NUMERIC(10, 2), s UNSIGNED BIG INT, x, w DOUBLE PRECISION)")
  self.db:execute("INSERT INTO typed (i) VALUES (1)")
  local function types(text)
    local out = {}
    for i, column in ipairs(self.db:query(text):columns()) do out[i] = column.name .. "=" .. tostring(column.type) end
    return table.concat(out, ",")
  end
  -- as declared, spaces and arguments included; none when the column has no declaration (an expression, an aggregate)
  self:assert_equal("i=INTEGER,v=VARCHAR(20),d=DATETIME,n=NUMERIC(10, 2),s=UNSIGNED BIG INT,x=nil,w=DOUBLE PRECISION",
    types("SELECT * FROM typed"))
  self:assert_equal("n=nil,c=nil,i=INTEGER,renamed=VARCHAR(20)", types("SELECT i + 1 AS n, count(*) AS c, i, v AS renamed FROM typed"))
  -- no row: the columns are still there
  self:assert_equal("i=INTEGER,v=VARCHAR(20)", types("SELECT i, v FROM typed WHERE i < 0"))
  -- a view and a join keep the declaration of the table the column comes from
  self.db:execute("CREATE VIEW typed_view AS SELECT i, d FROM typed")
  self:assert_equal("i=INTEGER,d=DATETIME", types("SELECT * FROM typed_view"))
  self:assert_equal("i=INTEGER,id=INTEGER", types("SELECT typed.i, t.id FROM typed, t"))
  -- a statement that has no column, and a pragma
  self:assert_equal(0, #self.db:execute("UPDATE typed SET i = 2"):columns())
  self:assert_equal("", types("CREATE TABLE other (a TEXT)"))
  self:assert_equal(1, #self.db:query("PRAGMA user_version"):columns())
end)

guarded("test_a_query_without_a_row_gives_an_empty_result_with_its_columns", function(self)
  local rs = self.db:query("SELECT id, name FROM t WHERE id < 0")
  self:assert_equal(0, rs:count())
  self:assert_equal(2, #rs:columns())
  self:assert_equal("name", rs:columns()[2].name)
end)

guarded("test_named_parameters_and_null_binding", function(self)
  self.db:execute("INSERT INTO t (id, name) VALUES (:id, :name)", { id = 7, name = sql.NULL })
  local row = self.db:query("SELECT id, name FROM t WHERE id = :id", { id = 7 }):first()
  self:assert_equal(7, row.id)
  self:assert_true(row.name == sql.NULL)
end)

guarded("test_parameters_are_bound_not_interpolated", function(self)
  self.db:execute("INSERT INTO t (name) VALUES ($1)", { "x'); DROP TABLE t; --" })
  self:assert_equal(1, self.db:query("SELECT count(*) FROM t"):scalar())
end)

guarded("test_text_with_nul_and_utf8_and_blobs_round_trip", function(self)
  local values = { "a\0b", "é€😀", "", "\0", "\xff\xfe\0" }
  for i, value in ipairs(values) do self.db:execute("INSERT INTO t (id, b) VALUES ($1, $2)", { i, value }) end
  for i, value in ipairs(values) do
    local row = self.db:query("SELECT b, length(CAST(b AS BLOB)) AS bytes FROM t WHERE id = $1", { i }):first()
    self:assert_equal(value, row.b)
    self:assert_equal(#value, row.bytes) -- the NUL is stored, not the end of the text
  end
  -- valid UTF-8 is stored as text, bytes that are not as a blob
  self:assert_equal("text", self.db:query("SELECT typeof(b) FROM t WHERE id = 2"):scalar())
  self:assert_equal("blob", self.db:query("SELECT typeof(b) FROM t WHERE id = 5"):scalar())
end)

guarded("test_booleans_numbers_and_the_extremes_are_bound", function(self)
  local row = self.db:query("SELECT $1 AS t, $2 AS f, $3 AS i, $4 AS r, $5 AS big", { true, false, math.mininteger, -0.5, 1 / 0 }):first()
  self:assert_equal(1, row.t)
  self:assert_equal(0, row.f)
  self:assert_equal(math.mininteger, row.i)
  self:assert_equal(-0.5, row.r)
  self:assert_equal(1 / 0, row.big)
  self:assert_error(function() self.db:query("SELECT $1", { 0 / 0 }) end, { class = core.ArgumentError })
  self:assert_error(function() self.db:query("SELECT $1", { {} }) end, { class = core.ArgumentError })
  self:assert_equal(1, self.db:query("SELECT 1"):scalar()) -- still usable
end)

guarded("test_an_empty_statement_is_an_argument_error", function(self)
  self:assert_error(function() self.db:query("") end, { class = core.ArgumentError, pattern = "empty" })
  self:assert_error(function() self.db:query("-- nothing") end, { class = core.ArgumentError })
  self:assert_equal(1, self.db:query("SELECT 1;"):scalar())
end)

guarded("test_a_wrong_number_of_parameters_is_an_argument_error", function(self)
  self:assert_error(function() self.db:query("SELECT $1, $2", { 1 }) end, { class = core.ArgumentError })
  self:assert_error(function() self.db:query("SELECT :a", {}) end, { class = core.ArgumentError })
  self:assert_error(function() self.db:query("SELECT 1; SELECT 2") end, { class = core.ArgumentError, pattern = "one statement" })
  self:assert_equal(1, self.db:query("SELECT 1"):scalar())
end)

guarded("test_prepared_statement_is_reusable_and_closable", function(self)
  local s = self.db:prepare("INSERT INTO t (name) VALUES ($1)")
  s:execute({ "a" })
  s:execute({ "b" })
  s:close()
  s:close()
  self:assert_equal(2, self.db:query("SELECT count(*) FROM t"):scalar())
  self:assert_error(function() s:execute({ "c" }) end, { class = core.StateError })
  self:assert_error(function() self.db:prepare("SELEKT") end, { class = sql.SyntaxError })
end)

guarded("test_unique_violation_is_an_integrity_error_without_the_value", function(self)
  self.db:execute("INSERT INTO t (name) VALUES ('secret-value')")
  local err = self:assert_error(function() self.db:execute("INSERT INTO t (name) VALUES ('secret-value')") end,
    { class = sql.IntegrityViolationError })
  self:assert_equal("unique", err.context.kind)
  self:assert_equal("23505", err.context.sqlstate)
  self:assert_equal(2067, err.context.native_code)
  self:assert_true(tostring(err):find("secret-value", 1, true) == nil)
end)

guarded("test_constraint_kinds", function(self)
  self.db:execute("CREATE TABLE k (a INTEGER NOT NULL, b INTEGER CHECK (b > 0))")
  local err = self:assert_error(function() self.db:execute("INSERT INTO k (a, b) VALUES (NULL, 1)") end, { class = sql.IntegrityViolationError })
  self:assert_equal("not_null", err.context.kind)
  err = self:assert_error(function() self.db:execute("INSERT INTO k (a, b) VALUES (1, 0)") end, { class = sql.IntegrityViolationError })
  self:assert_equal("check", err.context.kind)
end)

guarded("test_syntax_error_and_missing_table", function(self)
  self:assert_error(function() self.db:query("SELEKT 1") end, { class = sql.SyntaxError })
  self:assert_error(function() self.db:query("SELECT * FROM missing") end, { class = sql.SyntaxError, pattern = "no such table" })
  self:assert_equal(1, self.db:query("SELECT 1"):scalar())
end)

guarded("test_foreign_keys_are_enforced_by_default_and_can_be_turned_off", function(self)
  self.db:execute("CREATE TABLE p (id INTEGER PRIMARY KEY)")
  self.db:execute("CREATE TABLE c (p INTEGER REFERENCES p(id))")
  local err = self:assert_error(function() self.db:execute("INSERT INTO c VALUES (1)") end, { class = sql.IntegrityViolationError })
  self:assert_equal("foreign_key", err.context.kind)
  local lax = connect({ foreign_keys = false })
  lax:execute("CREATE TABLE p (id INTEGER PRIMARY KEY)")
  lax:execute("CREATE TABLE c (p INTEGER REFERENCES p(id))")
  lax:execute("INSERT INTO c VALUES (1)")
  lax:close()
end)

guarded("test_double_quoted_strings_are_identifiers_only", function(self)
  self.db:execute("INSERT INTO t (name) VALUES ('a')")
  self:assert_error(function() self.db:query('SELECT "no_such_column"') end, { class = sql.SyntaxError, pattern = "no such column" })
  self:assert_error(function() self.db:execute('INSERT INTO t (name) VALUES ("a")') end, { class = sql.SyntaxError })
  self:assert_equal("a", self.db:query('SELECT "name" FROM t'):scalar())
end)

guarded("test_extensions_cannot_be_loaded", function(self)
  self:assert_error(function() self.db:query("SELECT load_extension('nothing')") end, { class = sql.DatabaseError })
end)

guarded("test_transaction_commits_and_rolls_back", function(self)
  self.db:transaction(function() self.db:execute("INSERT INTO t (name) VALUES ('a')") end)
  pcall(self.db.transaction, self.db, function()
    self.db:execute("INSERT INTO t (name) VALUES ('b')")
    error("boom", 0)
  end)
  self:assert_equal(1, self.db:query("SELECT count(*) FROM t"):scalar())
end)

guarded("test_savepoint_rolls_back_only_the_nested_part", function(self)
  self.db:transaction(function()
    self.db:execute("INSERT INTO t (name) VALUES ('a')")
    pcall(self.db.transaction, self.db, function()
      self.db:execute("INSERT INTO t (name) VALUES ('b')")
      error("boom", 0)
    end)
  end)
  self:assert_equal(1, self.db:query("SELECT count(*) FROM t"):scalar())
end)

guarded("test_unsupported_transaction_options_are_refused", function(self)
  self:assert_error(function() self.db:transaction(function() end, { isolation = "read committed" }) end, { class = core.ArgumentError })
  self:assert_error(function() self.db:transaction(function() end, { read_only = true }) end, { class = core.ArgumentError })
  self.db:transaction(function() end, { isolation = "serializable" })
end)

guarded("test_reset_rolls_back_a_transaction_left_open", function(self)
  pcall(sql.transaction, self.db, function()
    self.db:execute("INSERT INTO t (name) VALUES ('a')")
    self.db:reset() -- the pool's view: roll back what is open
    error("abandoned", 0)
  end)
  self:assert_equal(0, self.db:query("SELECT count(*) FROM t"):scalar())
  self.db:reset() -- nothing open: nothing to do
  self:assert_false(self.db:is_closed())
  self:assert_equal(1, self.db:query("SELECT 1"):scalar())
end)

guarded("test_blob_and_integer_round_trip", function(self)
  self.db:execute("INSERT INTO t (id, b) VALUES ($1, $2)", { math.maxinteger, "\0\1\2" })
  local row = self.db:query("SELECT id, b FROM t"):first()
  self:assert_equal(math.maxinteger, row.id)
  self:assert_equal("\0\1\2", row.b)
end)

guarded("test_an_unopenable_path_is_a_connection_error", function(self)
  local err = self:assert_error(function() connect({ path = "/nonexistent-dir/x.db" }) end, { class = sql.ConnectionError })
  self:assert_equal(14, err.context.native_code)
  self:assert_equal("08001", err.context.sqlstate)
end)

guarded("test_a_file_that_is_not_a_database_is_a_connection_error", function(self)
  local path = temporary()
  local file = assert(io.open(path, "wb"))
  file:write(("this is not a database file"):rep(200))
  file:close()
  self:assert_error(function() connect({ path = path }) end, { class = sql.ConnectionError })
end)

guarded("test_a_bad_url_scheme_is_refused", function(self)
  self:assert_error(function() connect("postgresql://h/db") end, { class = core.ArgumentError })
  self:assert_error(function() connect({ journal_mode = "bogus" }) end, { class = core.ArgumentError })
end)

guarded("test_expression_trees_are_translated_and_run", function(self)
  local query = require("hecate.query")
  local items = query.relation("t", { attribute_names = { "id", "name" } })
  self.db:execute("INSERT INTO t (id, name) VALUES (1, 'a'), (2, 'b')")
  local rs = self.db:query(query.from(items):selection(items.id:greater_than(1)):projection(items.id))
  self:assert_equal(1, rs:count())
  self:assert_equal(2, rs:scalar())
end)

guarded("test_max_rows_bounds_a_result_and_keeps_the_connection", function(self)
  local bounded = connect({ path = ":memory:", max_rows = 3 })
  self:assert_equal(3, bounded:query(recursive(3)):count())
  local err = self:assert_error(function() bounded:query(recursive(4)) end, { class = sql.DatabaseError, pattern = "max_rows" })
  self:assert_equal("max_rows", err.context.reason)
  self:assert_false(bounded:is_closed())
  self:assert_equal(1, bounded:query("SELECT 1"):count())
  self:assert_equal(3, bounded:query(recursive(3)):count()) -- the statement was reset, not left half way
  bounded:close()
end)

guarded("test_statement_cache_survives_overflow_and_schema_changes", function(self)
  local cached = connect({ path = ":memory:", statement_cache_size = 2 })
  cached:execute("CREATE TABLE c (a INTEGER)")
  for i = 1, 5 do
    cached:execute("INSERT INTO c (a) VALUES (?)", { i })
    cached:query("SELECT a FROM c WHERE a > " .. i) -- distinct texts overflow the cache
  end
  self:assert_equal(5, cached:query("SELECT count(*) AS n FROM c"):first().n)
  cached:execute("ALTER TABLE c ADD COLUMN b INTEGER") -- cached statements are prepared again by SQLite
  self:assert_equal(5, cached:query("SELECT count(*) AS n FROM c"):first().n)
  self:assert_equal(5, cached:query("SELECT a, b FROM c ORDER BY a"):count())
  self:assert_error(function() cached:execute("SELECT * FROM nope") end, { pattern = "no such table" })
  self:assert_equal(5, cached:query("SELECT count(*) AS n FROM c"):first().n)
  cached:close()
  local plain = connect({ path = ":memory:", statement_cache_size = 0 })
  self:assert_equal(2, plain:query("SELECT 1 + 1 AS n"):first().n)
  self:assert_equal(2, plain:query("SELECT 1 + 1 AS n"):first().n)
  self:assert_equal(2, plain:prepare("SELECT 1 + 1 AS n"):query():first().n)
  plain:close()
end)

guarded("test_a_file_database_uses_wal_and_a_read_only_one_refuses_writes", function(self)
  local path = temporary()
  os.remove(path)
  local db = connect({ path = path })
  self:assert_equal("wal", db:query("PRAGMA journal_mode"):scalar())
  db:execute("CREATE TABLE f (a)")
  db:execute("INSERT INTO f VALUES (1)")
  db:close()
  local readonly = connect({ path = path, readonly = true })
  self:assert_equal(1, readonly:query("SELECT a FROM f"):scalar())
  self:assert_error(function() readonly:execute("INSERT INTO f VALUES (2)") end, { class = sql.DatabaseError, pattern = "readonly" })
  readonly:close()
  self:assert_error(function() connect({ path = path .. ".missing", readonly = true }) end, { class = sql.ConnectionError })
  local delete = connect({ path = path, journal_mode = "delete" })
  self:assert_equal("delete", delete:query("PRAGMA journal_mode"):scalar())
  delete:close()
end)

guarded("test_a_lock_that_outlasts_the_busy_timeout_is_a_serialization_failure", function(self)
  local path = temporary()
  os.remove(path)
  local a = connect({ path = path })
  local b = connect({ path = path, busy_timeout = 0 })
  a:execute("CREATE TABLE l (a)")
  a:execute("BEGIN IMMEDIATE")
  local err = self:assert_error(function() b:execute("INSERT INTO l VALUES (1)") end, { class = sql.SerializationFailureError })
  self:assert_equal("40001", err.context.sqlstate)
  a:execute("ROLLBACK")
  b:execute("INSERT INTO l VALUES (1)")
  a:close()
  b:close()
end)

guarded("test_closing_twice_and_using_a_closed_connection", function(self)
  local c = connect({ path = ":memory:" })
  c:close()
  c:close()
  self:assert_true(c:is_closed())
  self:assert_false(c:ping())
  self:assert_error(function() c:query("SELECT 1") end, { class = core.StateError })
  self:assert_error(function() c:prepare("SELECT 1") end, { class = core.StateError })
  self:assert_error(function() c:transaction(function() end) end)
end)

guarded("test_closing_while_a_call_runs_does_not_wait_for_it", function(self)
  local c = connect({ path = ":memory:" })
  local raised
  local call = reactor.fork(function()
    local ok, err = pcall(c.query, c, recursive(2000000000, "count(*)"))
    raised = not ok and err
  end)
  reactor.sleep(0.05)
  local started = reactor.now()
  c:close()
  self:assert_true(reactor.now() - started < 0.5)
  reactor.join(call)
  self:assert_true(core.is_instance_of(raised, sql.ConnectionError), tostring(raised))
end)

guarded("test_a_connection_that_is_dropped_is_closed_by_the_collector", function(self)
  local before = reactor.Reactor.open_handles()
  do
    local c = connect({ path = ":memory:" })
    self:assert_equal(1, c:query("SELECT 1"):scalar())
  end
  collectgarbage()
  collectgarbage()
  reactor.sleep(0.05)
  self:assert_equal(before, reactor.Reactor.open_handles())
end)

guarded("test_an_expired_deadline_interrupts_the_statement", function(self)
  local c = connect({ path = ":memory:" })
  local ticks, stop = 0, false
  local timer = reactor.fork(function() while not stop do reactor.sleep(0.01) ticks = ticks + 1 end end)
  local started = reactor.now()
  local err = self:assert_error(function()
    reactor.deadline(0.2, function() return c:query(recursive(2000000000, "count(*)")) end)
  end, { class = core.DeadlineExceededError })
  local elapsed = reactor.now() - started
  stop = true
  reactor.join(timer)
  self:assert_true(err ~= nil)
  self:assert_true(elapsed < 3, "the statement was not interrupted: " .. elapsed .. " s")
  -- a held reactor ticks at most once; a loaded runner can stall for most of the 0.2 s
  self:assert_true(ticks >= 2, "the reactor was blocked: " .. ticks .. " ticks")
  self:assert_true(c:is_closed())
  -- another connection is unaffected
  self:assert_equal(1, self.db:query("SELECT 1"):scalar())
end)

guarded("test_a_cancelled_call_interrupts_the_statement", function(self)
  local c = connect({ path = ":memory:" })
  local call = reactor.fork(function() return c:query(recursive(2000000000, "count(*)")) end)
  reactor.sleep(0.1)
  local started = reactor.now()
  call:cancel()
  self:assert_error(function() reactor.join(call) end)
  self:assert_true(reactor.now() - started < 3)
  self:assert_true(c:is_closed())
end)

guarded("test_concurrent_calls_of_one_connection_are_serialised", function(self)
  local errors = 0
  local function work(base)
    for i = 1, 20 do
      local ok = pcall(self.db.execute, self.db, "INSERT INTO t (id) VALUES ($1)", { base + i })
      if not ok then errors = errors + 1 end
      self.db:query(recursive(2000)) -- a call long enough for the other coroutine to try its own
    end
  end
  reactor.join(reactor.fork(work, 0), reactor.fork(work, 100))
  self:assert_equal(0, errors) -- the module refuses a second call that starts while one runs
  self:assert_equal(40, self.db:query("SELECT count(*) FROM t"):scalar())
end)

guarded("test_two_connections_run_in_parallel_without_blocking_the_reactor", function(self)
  local a, b = connect({ path = ":memory:" }), connect({ path = ":memory:" })
  local one, two = reactor.fork(function() return a:query(recursive(300000, "count(*)")):scalar() end),
    reactor.fork(function() return b:query(recursive(300000, "count(*)")):scalar() end)
  local x, y = reactor.join(one, two)
  self:assert_equal(300000, x)
  self:assert_equal(300000, y)
  a:close()
  b:close()
end)

guarded("test_a_large_result_is_complete", function(self)
  local rs = self.db:query(recursive(20000, "n, 'name-' || n AS s, n / 3e0 AS score"))
  self:assert_equal(20000, rs:count())
  local last
  for row in rs:rows() do last = row end
  self:assert_equal(20000, last.n)
  self:assert_equal("name-20000", last.s)
end)

guarded("test_the_module_is_compiled_without_extension_loading_and_double_quoted_strings", function(self)
  local options = {}
  for _, name in ipairs(core.require_native("hecate.sqlite.native").compile_options()) do options[name] = true end
  self:assert_true(options["OMIT_LOAD_EXTENSION"], "built without the flags of tools/tasks/build_native.lua")
  self:assert_true(options["DQS=0"], "built without the flags of tools/tasks/build_native.lua")
end)

guarded("test_the_defensive_mode_protects_the_schema", function(self)
  self.db:execute("PRAGMA writable_schema = ON")
  self:assert_error(function() self.db:execute("UPDATE sqlite_schema SET name = 'x' WHERE name = 't'") end,
    { class = sql.DatabaseError })
end)

guarded("test_last_insert_id_is_reported_after_an_insertion_only", function(self)
  local inserted = self.db:execute("INSERT INTO t (id, name) VALUES (5, 'a'), (6, 'b')")
  self:assert_equal(6, inserted:last_insert_id())
  local updated = self.db:execute("UPDATE t SET n = 1")
  self:assert_equal(2, updated:affected())
  self:assert_equal(nil, updated:last_insert_id())
  local deleted = self.db:execute("DELETE FROM t WHERE id = 5")
  self:assert_equal(1, deleted:affected())
  self:assert_equal(nil, deleted:last_insert_id())
  local replaced = self.db:execute("/* c */ REPLACE INTO t (id, name) VALUES (6, 'c')")
  self:assert_equal(6, replaced:last_insert_id())
  local with = self.db:execute("WITH x(a) AS (SELECT 9) INSERT INTO t (id, name) SELECT a, 'z' FROM x")
  self:assert_equal(9, with:last_insert_id())
  self:assert_equal(nil, self.db:execute("WITH x(a) AS (SELECT 6) UPDATE t SET n = 2 WHERE id IN x"):last_insert_id())
end)

guarded("test_a_max_rows_failure_of_a_returning_insertion_has_already_written", function(self)
  local bounded = connect({ path = ":memory:", max_rows = 1 })
  bounded:execute("CREATE TABLE r (a)")
  self:assert_error(function() bounded:execute("INSERT INTO r VALUES (1), (2) RETURNING a") end, { pattern = "max_rows" })
  self:assert_equal(2, bounded:query("SELECT count(*) FROM r"):scalar())
  bounded:close()
end)

guarded("test_a_call_that_waits_for_a_lock_ends_at_its_deadline", function(self)
  local path = temporary()
  os.remove(path)
  local holder = connect({ path = path })
  local waiter = connect({ path = path, busy_timeout = 5000 })
  holder:execute("CREATE TABLE l (a)")
  holder:execute("BEGIN IMMEDIATE")
  local started = reactor.now()
  self:assert_error(function()
    reactor.deadline(0.3, function() return waiter:execute("INSERT INTO l VALUES (1)") end)
  end, { class = core.DeadlineExceededError })
  self:assert_true(reactor.now() - started < 1.5, "the wait for the lock was not ended: " .. (reactor.now() - started) .. " s")
  self:assert_true(waiter:is_closed())
  holder:execute("ROLLBACK")
  -- the timeout is still honoured. Both connections open before `holder` closes: `close` does not wait for the worker,
  -- and opening while the last connection of a WAL database cleans up can fail as locked (https://sqlite.org/wal.html)
  local other = connect({ path = path, busy_timeout = 200 })
  local second = connect({ path = path })
  holder:close()
  second:execute("BEGIN IMMEDIATE")
  started = reactor.now()
  self:assert_error(function() other:execute("INSERT INTO l VALUES (1)") end, { class = sql.SerializationFailureError })
  local waited = reactor.now() - started
  self:assert_true(waited >= 0.15 and waited < 2, "waited " .. waited .. " s")
  second:execute("ROLLBACK")
  second:close()
  other:close()
end)

guarded("test_dollar_parameters_out_of_order_are_refused_not_misbound", function(self)
  -- SQLite numbers `$n` by first appearance, so any other order would bind silently the wrong value
  self:assert_error(function() self.db:query("SELECT $2 AS x, $1 AS y", { "a", "b" }) end,
    { class = core.ArgumentError, pattern = "order" })
  local row = self.db:query("SELECT $1 AS x, $2 AS y, $1 AS z", { "a", "b" }):first()
  self:assert_equal("a,b,a", row.x .. "," .. row.y .. "," .. row.z)
end)

guarded("test_last_insert_id_is_not_reported_for_an_update_that_calls_replace", function(self)
  self.db:execute("INSERT INTO t (id, name) VALUES (1, 'a'), (4, 'b')")
  for _, text in ipairs({
    "WITH s(i) AS (SELECT 1) UPDATE t SET name = replace(name, 'a', 'z') WHERE id IN s",
    "WITH s(i) AS (SELECT 4) UPDATE OR REPLACE t SET n = 1 WHERE id IN s",
  }) do
    local updated = self.db:execute(text)
    self:assert_equal(1, updated:affected())
    self:assert_equal(nil, updated:last_insert_id(), text)
  end
  local replaced = self.db:execute("WITH s(i) AS (SELECT 7) REPLACE INTO t (id) SELECT i FROM s")
  self:assert_equal(7, replaced:last_insert_id())
end)

guarded("test_a_failed_commit_does_not_leave_the_transaction_open", function(self)
  self.db:execute("CREATE TABLE p (id INTEGER PRIMARY KEY)")
  self.db:execute("CREATE TABLE c (p INTEGER REFERENCES p(id) DEFERRABLE INITIALLY DEFERRED)")
  -- the deferred constraint is checked by COMMIT, which then leaves SQLite's transaction open
  local err = self:assert_error(function()
    self.db:transaction(function() self.db:execute("INSERT INTO c VALUES (1)") end)
  end, { class = sql.IntegrityViolationError })
  self:assert_equal("foreign_key", err.context.kind)
  self.db:transaction(function() self.db:execute("INSERT INTO p VALUES (2)") end)
  self:assert_equal(0, self.db:query("SELECT count(*) FROM c"):scalar())
  self:assert_equal(1, self.db:query("SELECT count(*) FROM p"):scalar())
end)

guarded("test_a_column_name_that_is_not_utf8_ends_the_connection_cleanly", function(self)
  -- written by another program: SQLite does not check the encoding of the schema
  local path = temporary()
  os.remove(path)
  local db = connect({ path = path, journal_mode = "delete" })
  db:execute('CREATE TABLE t ("aZZ" INTEGER)')
  db:execute("INSERT INTO t VALUES (1)")
  db:close()
  local file = assert(io.open(path, "rb"))
  local bytes = file:read("a"):gsub("aZZ", "a\xff\xfe")
  file:close()
  file = assert(io.open(path, "wb"))
  file:write(bytes)
  file:close()
  local broken = connect({ path = path, journal_mode = "delete" })
  self:assert_error(function() broken:query("SELECT * FROM t") end, { class = sql.ConnectionError })
  self:assert_true(broken:is_closed())
end)

guarded("test_closing_right_after_a_statement_is_sent_still_interrupts_it", function(self)
  local path = temporary()
  os.remove(path)
  local running = connect({ path = path, journal_mode = "delete" })
  running:execute("CREATE TABLE w (a)")
  -- sent and closed without suspending: the worker may not have started the statement yet
  running._handle:query("INSERT INTO w " .. recursive(100000000000, "count(*)"), nil, 0)
  running:close()
  local other = connect({ path = path, journal_mode = "delete", busy_timeout = 5000 })
  reactor.sleep(0.05)
  other:execute("INSERT INTO w VALUES (1)")
  self:assert_equal(1, other:query("SELECT count(*) FROM w"):scalar())
  other:close()
end)

-- Typed values (OQ-204): a relation built with the definition API, written, read back and queried with trees.
guarded("test_typed_values_are_written_and_queried", function(self)
    local c = self.db
    local query = require("hecate.query")
    local types = query.definition.types
    local column = query.definition.attribute_definition
    c:execute(query.definition.create_relation("typed_values",
      column("id", types.uuid, { not_null = true }), column("day", types.date), column("price", types.decimal(12, 2)),
      column("at", types.timestamp), column("bytes", types.binary), query.definition.primary_key({ "id" })))
    local r = query.relation("typed_values")
    local id = sql.Uuid("12345678-1234-5678-1234-567812345678")
    local day, price = sql.Date(2024, 2, 29), sql.Decimal("1234567.5")
    local at = sql.Timestamp(sql.Date(2024, 2, 29), 13, 14, 15.5)
    c:execute(query.insert(r, { "id", "day", "price", "at", "bytes" })
      :values({ id, day, price, at, "\0\1\255" }))
    local row = c:query(query.from(r):selection(query.conjunction(r.id:equals(id), r.day:equals(day), r.price:equals(price),
      r.at:between(at, at), r.day:in_list({ day }), r.bytes:equals("\0\1\255")))):first()
    self:assert_true(row ~= nil, "no tuple")
    self:assert_equal(tostring(id), tostring(row.id))
    self:assert_equal("2024-02-29", tostring(row.day))
    self:assert_equal("1234567.5", ("%.1f"):format(row.price))
    self:assert_match("^2024%-02%-29 13:14:15%.50*Z?$", tostring(row.at))
    self:assert_equal("\0\1\255", row.bytes)
    -- a decimal beyond the 15 digits that SQLite keeps is refused rather than rounded, and so is an array
    self:assert_error(function() c:query("SELECT ?", { sql.Decimal("1234567890.123456") }) end, { class = core.ArgumentError })
    self:assert_error(function() c:query("SELECT ?", { sql.Array({ 1 }) }) end, { class = core.ArgumentError })
end)

guarded("test_ping_answers", function(self)
  self:assert_true(self.db:ping())
end)
end
