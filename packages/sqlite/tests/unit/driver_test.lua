-- The hecate.sql driver of SQLite, over in-memory databases: the conformance suite and the behaviour of the dialect.
local test = require("hecate.test")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")
local core = require("hecate.core")

local T = test.Case("SqliteDriverTest")

sql.conformance.add(T, { make_driver = sqlite.driver, target = "sqlite://:memory:" })

function T:set_up()
  self.db = sqlite.connect({ path = ":memory:" })
  self.db:execute("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT UNIQUE, n REAL, b BLOB)")
end

function T:tear_down() self.db:close() end

function T:test_descriptor_reports_the_dialect_and_version()
  local d = self.db:descriptor()
  self:assert_equal("sqlite", d.dialect)
  self:assert_equal("3.55.0", d.version)
end

function T:test_insert_reports_affected_and_last_insert_id()
  local rs = self.db:execute("INSERT INTO t (name) VALUES ($1), ($2)", { "a", "b" })
  self:assert_equal(2, rs:affected())
  self:assert_equal(2, rs:last_insert_id())
end

function T:test_query_returns_tuples_by_name_and_position_with_null()
  self.db:execute("INSERT INTO t (name, n) VALUES ($1, $2)", { "a", 1.5 })
  local row = self.db:query("SELECT id, name, n, b FROM t"):first()
  self:assert_equal(1, row.id)
  self:assert_equal("a", row[2])
  self:assert_equal(1.5, row.n)
  self:assert_true(row.b == sql.NULL)
end

function T:test_named_parameters_and_null_binding()
  self.db:execute("INSERT INTO t (id, name) VALUES (:id, :name)", { id = 7, name = sql.NULL })
  local row = self.db:query("SELECT id, name FROM t WHERE id = :id", { id = 7 }):first()
  self:assert_equal(7, row.id)
  self:assert_true(row.name == sql.NULL)
end

function T:test_parameters_are_bound_not_interpolated()
  self.db:execute("INSERT INTO t (name) VALUES ($1)", { "x'); DROP TABLE t; --" })
  self:assert_equal(1, self.db:query("SELECT count(*) FROM t"):scalar())
end

function T:test_prepared_statement_is_reusable_and_closable()
  local s = self.db:prepare("INSERT INTO t (name) VALUES ($1)")
  s:execute({ "a" })
  s:execute({ "b" })
  s:close()
  self:assert_equal(2, self.db:query("SELECT count(*) FROM t"):scalar())
  self:assert_error(function() s:execute({ "c" }) end)
end

function T:test_unique_violation_is_an_integrity_error()
  self.db:execute("INSERT INTO t (name) VALUES ('a')")
  local ok, err = pcall(self.db.execute, self.db, "INSERT INTO t (name) VALUES ('a')")
  self:assert_true(not ok)
  self:assert_true(core.is_instance_of(err, sql.IntegrityViolationError))
  self:assert_equal("unique", err.context.kind)
  self:assert_equal("23505", err.context.sqlstate)
end

function T:test_syntax_error_and_missing_table()
  local ok, err = pcall(self.db.query, self.db, "SELEKT 1")
  self:assert_true(not ok and core.is_instance_of(err, sql.SyntaxError))
  ok, err = pcall(self.db.query, self.db, "SELECT * FROM missing")
  self:assert_true(not ok and core.is_instance_of(err, sql.SyntaxError))
end

function T:test_transaction_commits_and_rolls_back()
  self.db:transaction(function() self.db:execute("INSERT INTO t (name) VALUES ('a')") end)
  pcall(self.db.transaction, self.db, function()
    self.db:execute("INSERT INTO t (name) VALUES ('b')")
    error("boom", 0)
  end)
  self:assert_equal(1, self.db:query("SELECT count(*) FROM t"):scalar())
end

function T:test_savepoint_rolls_back_only_the_nested_part()
  self.db:transaction(function()
    self.db:execute("INSERT INTO t (name) VALUES ('a')")
    pcall(self.db.transaction, self.db, function()
      self.db:execute("INSERT INTO t (name) VALUES ('b')")
      error("boom", 0)
    end)
  end)
  self:assert_equal(1, self.db:query("SELECT count(*) FROM t"):scalar())
end

function T:test_unsupported_transaction_options_are_refused()
  self:assert_error(function() self.db:transaction(function() end, { isolation = "read committed" }) end)
  self:assert_error(function() self.db:transaction(function() end, { read_only = true }) end)
  self.db:transaction(function() end, { isolation = "serializable" })
end

function T:test_reset_rolls_back_a_transaction_left_open()
  local finish = sql.transaction
  local seen
  pcall(finish, self.db, function()
    self.db:execute("INSERT INTO t (name) VALUES ('a')")
    seen = true
    self.db:reset() -- the pool's view: roll back what is open
    error("abandoned", 0)
  end)
  self:assert_true(seen)
  self:assert_equal(0, self.db:query("SELECT count(*) FROM t"):scalar())
end

function T:test_blob_and_integer_round_trip()
  self.db:execute("INSERT INTO t (id, b) VALUES ($1, $2)", { math.maxinteger, "\0\1\2" })
  local row = self.db:query("SELECT id, b FROM t"):first()
  self:assert_equal(math.maxinteger, row.id)
  self:assert_equal("\0\1\2", row.b)
end

function T:test_foreign_keys_are_enforced_by_default()
  self.db:execute("CREATE TABLE p (id INTEGER PRIMARY KEY)")
  self.db:execute("CREATE TABLE c (p INTEGER REFERENCES p(id))")
  local ok, err = pcall(self.db.execute, self.db, "INSERT INTO c VALUES (1)")
  self:assert_true(not ok and err.context.kind == "foreign_key")
end

function T:test_an_unopenable_path_is_a_connection_error()
  local ok, err = pcall(sqlite.connect, { path = "/nonexistent-dir/x.db" })
  self:assert_true(not ok and core.is_instance_of(err, sql.ConnectionError))
end

function T:test_a_bad_url_scheme_is_refused()
  self:assert_error(function() sqlite.connect("postgresql://h/db") end)
end

function T:test_expression_trees_are_translated_and_run()
  local query = require("hecate.query")
  local items = query.relation("t", { attribute_names = { "id", "name" } })
  self.db:execute("INSERT INTO t (id, name) VALUES (1, 'a'), (2, 'b')")
  local rs = self.db:query(query.from(items):selection(items.id:greater_than(1)):projection(items.id))
  self:assert_equal(1, rs:count())
  self:assert_equal(2, rs:scalar())
end

function T:test_max_rows_bounds_a_result()
  local bounded = sqlite.connect({ path = ":memory:", max_rows = 3 })
  local text = "WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM r WHERE n < %d) SELECT n FROM r"
  self:assert_equal(3, bounded:query(text:format(3)):count())
  self:assert_error(function() bounded:query(text:format(4)) end, "max_rows")
  self:assert_equal(1, bounded:query("SELECT 1"):count()) -- the connection stays usable
  bounded:close()
end

function T:test_statement_cache_is_bounded_and_survives_schema_changes()
  local cached = sqlite.connect({ path = ":memory:", statement_cache_size = 2 })
  cached:execute("CREATE TABLE c (a INTEGER)")
  for i = 1, 5 do
    cached:execute("INSERT INTO c (a) VALUES (?)", { i })
    cached:query("SELECT a FROM c WHERE a > " .. i) -- distinct texts overflow the cache
  end
  self:assert_equal(2, #cached._queue)
  self:assert_equal(5, cached:query("SELECT count(*) AS n FROM c"):first().n)
  cached:execute("ALTER TABLE c ADD COLUMN b INTEGER") -- cached statements are prepared again by SQLite
  self:assert_equal(5, cached:query("SELECT count(*) AS n FROM c"):first().n)
  self:assert_error(function() cached:execute("SELECT * FROM nope") end, "no such table")
  self:assert_equal(5, cached:query("SELECT count(*) AS n FROM c"):first().n)
  cached:close()
  local plain = sqlite.connect({ path = ":memory:", statement_cache_size = 0 })
  self:assert_equal(2, plain:query("SELECT 1 + 1 AS n"):first().n)
  self:assert_equal(0, #plain._queue)
  plain:close()
end

return T
