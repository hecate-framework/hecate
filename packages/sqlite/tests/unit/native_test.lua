-- The C binding of SQLite (csrc/native.c), through in-memory databases. The native module is required at run time: a
-- module that is not built fails the file with the build command.
local test = require("hecate.test")
local T = test.Case("SqliteNativeTest")

local built, native = pcall(require, "hecate.sqlite.native")

function T:set_up()
  if not built then self:fail("hecate.sqlite.native is not built: run `lua tools/run.lua build-native sqlite`\n" .. tostring(native)) end
  self.db = assert(native.open(":memory:"))
end

function T:tear_down()
  if self.db then self.db:close() end
end

-- Runs a statement to the end and returns its rows as lists.
local function rows(db, sql, ...)
  local stmt = assert(db:prepare(sql))
  for i = 1, select("#", ...) do assert(stmt:bind(i, (select(i, ...)))) end
  local out = {}
  while true do
    local more, message = stmt:step()
    if more == nil then error(message) end
    if not more then break end
    local row = {}
    for i = 1, stmt:column_count() do row[i] = stmt:column(i) end
    out[#out + 1] = row
  end
  stmt:finalize()
  return out
end

function T:test_version_and_serialized_threading()
  local text, number = native.version()
  self:assert_equal("3.55.0", text)
  self:assert_equal(3055000, number)
  self:assert_equal(1, native.threadsafe())
end

function T:test_exec_creates_and_fills_a_table()
  self:assert_true(self.db:exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT); INSERT INTO t (name) VALUES ('a'), ('b');"))
  self:assert_equal(2, self.db:changes())
  self:assert_equal(2, self.db:last_insert_rowid())
  self:assert_equal({ { 1, "a" }, { 2, "b" } }, rows(self.db, "SELECT id, name FROM t ORDER BY id"))
end

function T:test_exec_failure_returns_message_and_code()
  local ok, message, code = self.db:exec("SELEKT 1")
  self:assert_nil(ok)
  self:assert_match("syntax error", message)
  self:assert_equal(1, code) -- SQLITE_ERROR
end

function T:test_prepare_failure_returns_message_and_code()
  local stmt, message, code = self.db:prepare("SELECT * FROM missing")
  self:assert_nil(stmt)
  self:assert_match("no such table", message)
  self:assert_equal(1, code)
end

function T:test_double_quoted_string_literal_is_refused()
  local stmt, message = self.db:prepare('SELECT "not_a_column"')
  self:assert_nil(stmt)
  self:assert_match("no such column", message)
end

function T:test_values_round_trip_with_their_types()
  local stmt = assert(self.db:prepare("SELECT ?1, ?2, ?3, ?4, ?5, ?6"))
  self:assert_equal(6, stmt:bind_parameter_count())
  assert(stmt:bind(1, 42))
  assert(stmt:bind(2, 1.5))
  assert(stmt:bind(3, "texte \0 nul"))
  assert(stmt:bind_blob(4, "\0\1\2"))
  assert(stmt:bind(5, nil))
  assert(stmt:bind(6, true))
  self:assert_true(stmt:step())
  local types = {}
  for i = 1, 6 do types[i] = stmt:column_type(i) end
  self:assert_equal({ "integer", "float", "text", "blob", "null", "integer" }, types)
  self:assert_equal(42, stmt:column(1))
  self:assert_equal("integer", math.type(stmt:column(1)))
  self:assert_equal(1.5, stmt:column(2))
  self:assert_equal("texte \0 nul", stmt:column(3))
  self:assert_equal("\0\1\2", stmt:column(4))
  self:assert_nil(stmt:column(5))
  self:assert_equal(1, stmt:column(6))
  self:assert_false(stmt:step())
end

function T:test_integers_keep_all_64_bits()
  local rows_ = rows(self.db, "SELECT ?", math.maxinteger)
  self:assert_equal(math.maxinteger, rows_[1][1])
  rows_ = rows(self.db, "SELECT ?", math.mininteger)
  self:assert_equal(math.mininteger, rows_[1][1])
end

function T:test_empty_text_and_empty_blob_are_empty_strings()
  local stmt = assert(self.db:prepare("SELECT ?1, ?2"))
  assert(stmt:bind(1, ""))
  assert(stmt:bind_blob(2, ""))
  self:assert_true(stmt:step())
  self:assert_equal("text", stmt:column_type(1))
  self:assert_equal("", stmt:column(1))
  self:assert_equal("blob", stmt:column_type(2))
  self:assert_equal("", stmt:column(2))
end

function T:test_named_parameters_and_column_names()
  local stmt = assert(self.db:prepare("SELECT :a AS first, @b AS second"))
  assert(stmt:bind(":a", 1))
  assert(stmt:bind("@b", "two"))
  self:assert_true(stmt:step())
  self:assert_equal("first", stmt:column_name(1))
  self:assert_equal("second", stmt:column_name(2))
  self:assert_equal("two", stmt:column(2))
  self:assert_error(function() stmt:bind(":missing", 1) end, "no parameter named")
  self:assert_error(function() stmt:bind(3, 1) end, "out of range")
  self:assert_error(function() stmt:column(3) end, "out of range")
  self:assert_error(function() stmt:bind(1, {}) end, "nil, boolean, number or string")
end

function T:test_reset_and_rebind_runs_a_statement_again()
  local stmt = assert(self.db:prepare("SELECT ? * 2"))
  assert(stmt:bind(1, 2))
  self:assert_true(stmt:step())
  self:assert_equal(4, stmt:column(1))
  self:assert_true(stmt:reset())
  assert(stmt:bind(1, 5))
  self:assert_true(stmt:step())
  self:assert_equal(10, stmt:column(1))
  stmt:clear_bindings()
  self:assert_true(stmt:reset())
  self:assert_true(stmt:step())
  self:assert_nil(stmt:column(1))
end

function T:test_constraint_violation_gives_the_extended_code()
  assert(self.db:exec("CREATE TABLE u (k TEXT UNIQUE)"))
  assert(self.db:exec("INSERT INTO u VALUES ('x')"))
  local stmt = assert(self.db:prepare("INSERT INTO u VALUES ('x')"))
  local ok, message, code = stmt:step()
  self:assert_nil(ok)
  self:assert_match("UNIQUE constraint failed", message)
  self:assert_equal(native.CONSTRAINT_UNIQUE, code)
  self:assert_equal(native.CONSTRAINT, code & 0xff)
end

function T:test_transactions_roll_back()
  assert(self.db:exec("CREATE TABLE t (n INTEGER)"))
  assert(self.db:exec("BEGIN; INSERT INTO t VALUES (1); ROLLBACK"))
  self:assert_equal({ { 0 } }, rows(self.db, "SELECT count(*) FROM t"))
  assert(self.db:exec("BEGIN; INSERT INTO t VALUES (1); COMMIT"))
  self:assert_equal({ { 1 } }, rows(self.db, "SELECT count(*) FROM t"))
end

function T:test_foreign_keys_are_off_by_default()
  self:assert_equal({ { 0 } }, rows(self.db, "PRAGMA foreign_keys"))
end

function T:test_extension_loading_is_not_compiled_in()
  local ok, message = self.db:exec("SELECT load_extension('x')")
  self:assert_nil(ok)
  self:assert_match("no such function", message)
end

function T:test_closed_handles_are_refused_and_close_is_idempotent()
  local stmt = assert(self.db:prepare("SELECT 1"))
  stmt:finalize()
  stmt:finalize()
  self:assert_error(function() stmt:step() end, "finalized")
  local db = assert(native.open(":memory:"))
  db:close()
  db:close()
  self:assert_error(function() db:exec("SELECT 1") end, "closed")
end

function T:test_a_statement_outlives_the_close_of_its_connection()
  local db = assert(native.open(":memory:"))
  local stmt = assert(db:prepare("SELECT 7"))
  db:close() -- close_v2: the connection is released with its last statement
  stmt:finalize()
  stmt = nil
  collectgarbage()
  self:assert_true(true)
end

function T:test_unreferenced_handles_are_collected_without_closing()
  for _ = 1, 50 do
    local db = assert(native.open(":memory:"))
    local stmt = assert(db:prepare("SELECT 1"))
    stmt:step()
  end
  collectgarbage()
  collectgarbage()
  self:assert_true(true)
end

function T:test_close_variable_releases_the_handle()
  local escaped
  do
    local db <close> = assert(native.open(":memory:"))
    escaped = db
  end
  self:assert_error(function() escaped:exec("SELECT 1") end, "closed")
end

function T:test_open_failure_returns_message_and_code()
  local db, message, code = native.open("/nonexistent-directory/x.db")
  self:assert_nil(db)
  self:assert_not_nil(message)
  self:assert_equal(native.CANTOPEN, code & 0xff)
  db, _, code = native.open("/nonexistent-directory/x.db", native.OPEN_READONLY)
  self:assert_nil(db)
  self:assert_equal(native.CANTOPEN, code & 0xff)
end

function T:test_busy_timeout_accepts_a_range_of_milliseconds()
  self:assert_true(self.db:busy_timeout(50))
  self:assert_error(function() self.db:busy_timeout(-1) end, "out of range")
end

function T:test_a_second_writer_gets_busy_on_a_shared_file()
  local path = os.tmpname()
  local a = assert(native.open(path))
  local b = assert(native.open(path))
  assert(a:exec("CREATE TABLE t (n); BEGIN IMMEDIATE"))
  local ok, _, code = b:exec("BEGIN IMMEDIATE")
  self:assert_nil(ok)
  self:assert_equal(native.BUSY, code & 0xff)
  assert(a:exec("COMMIT"))
  a:close()
  b:close()
  os.remove(path)
end

function T:test_tuples_returns_every_row_with_the_null_marker()
  local stmt = assert(self.db:prepare("SELECT 1, 'a', 1.5, NULL, x'00ff' UNION ALL SELECT 2, 'b', 2.5, NULL, x''"))
  local marker = {}
  local all = assert(stmt:tuples(marker))
  self:assert_equal(2, #all)
  self:assert_equal(1, all[1][1])
  self:assert_equal("a", all[1][2])
  self:assert_equal(1.5, all[1][3])
  self:assert_true(all[1][4] == marker)
  self:assert_equal("\0\255", all[1][5])
  self:assert_equal("", all[2][5])
  stmt:finalize()
  local named = assert(assert(self.db:prepare("SELECT 7 AS id, 'x' AS name, NULL AS gone")):tuples(marker))
  self:assert_equal(7, named[1].id)
  self:assert_equal("x", named[1].name)
  self:assert_equal(7, named[1][1])
  self:assert_true(named[1].gone == marker)
end

function T:test_tuples_without_a_marker_leaves_nil_and_an_empty_result_is_an_empty_list()
  local stmt = assert(self.db:prepare("SELECT NULL, 1"))
  local all = assert(stmt:tuples())
  self:assert_equal(1, #all)
  self:assert_equal(nil, all[1][1])
  self:assert_equal(1, all[1][2])
  local none = assert(self.db:prepare("SELECT 1 WHERE 0"))
  self:assert_equal(0, #assert(none:tuples()))
end

function T:test_tuples_stops_beyond_max_rows_and_reports_a_failing_step()
  local stmt = assert(self.db:prepare("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM r WHERE n < 10) SELECT n FROM r"))
  self:assert_equal(10, #assert(stmt:tuples(nil, 10)))
  stmt:reset()
  local result, message = stmt:tuples(nil, 9)
  self:assert_equal(nil, result)
  self:assert_equal("a result exceeds max_rows", message)
  stmt:reset()
  self:assert_error(function() stmt:tuples(nil, -1) end, "must not be negative")
  local failing = assert(self.db:prepare("SELECT abs(-9223372036854775807 - 1)"))
  local _, failure = failing:tuples()
  self:assert_true(failure:find("overflow", 1, true) ~= nil)
end

function T:test_a_nul_byte_in_a_text_or_a_path_is_refused()
  self:assert_error(function() self.db:exec("SELECT 1;\0SELECT 2") end, "NUL")
  self:assert_error(function() self.db:prepare("SELECT 1\0") end, "NUL")
  self:assert_error(function() native.open("a\0b") end, "NUL")
  self:assert_error(function() native.open(":memory:", 1 << 40) end, "out of range")
end

return require("hecate.core").finalise(T)
