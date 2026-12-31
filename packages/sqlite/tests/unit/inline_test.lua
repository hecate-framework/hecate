---@diagnostic disable: undefined-field, invisible, missing-fields, param-type-mismatch
-- The short reads that run on the calling thread (`native/README.md`, "Short reads"): which statements go to the worker,
-- that the reactor is not held, that a statement that cannot finish there is run again by the worker without harm, and
-- that a lock never blocks the reactor. `handle:stats()` counts the statements run on each thread (for these tests).
local test = require("hecate.test")
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local sql = require("hecate.sql")
local sqlite = require("hecate.sqlite")

local T = test.Case("SqliteInlineTest")
local AVAILABLE = pcall(core.require_native, "hecate.sqlite.native")

local files = {}
function T:set_up()
  if not AVAILABLE then
    if os.getenv("HECATE_REQUIRE_SQLITE_MODULE") == "1" then self:fail("hecate.sqlite.native cannot be loaded") end
    print("SKIP: hecate.sqlite.native is not built")
    self.skipped = true
  end
end
function T:tear_down()
  for _, file in ipairs(files) do
    for _, suffix in ipairs({ "", "-wal", "-shm", "-journal" }) do os.remove(file .. suffix) end
  end
  files = {}
end

local function guarded(name, body)
  T[name] = function(self)
    if self.skipped then return end
    return body(self)
  end
end

local function recursive(rows, selection)
  return ("WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM r WHERE n < %d) SELECT %s FROM r"):format(rows, selection or "n")
end

local function stats(connection) return connection._handle:stats() end

guarded("test_short_reads_run_on_the_calling_thread", function(self)
  local c = sqlite.connect(":memory:")
  c:execute("CREATE TABLE t (a)")
  local before = stats(c)
  for _, text in ipairs({ "SELECT 1", "select 2", "  -- note\n SELECT 3", "/* c */ SELECT (SELECT 4)", "VALUES (1), (2)",
    "WITH x(a) AS (SELECT 1) SELECT a FROM x", "SELECT a FROM t WHERE a = ?" }) do
    c:query(text, text:find("?", 1, true) and { 1 } or nil)
  end
  local after = stats(c)
  -- a statement that is preempted for longer than the budget is run again by the worker (a loaded machine): most stay
  self:assert_equal(7, (after.inline - before.inline) + (after.worker - before.worker))
  self:assert_true(after.inline - before.inline >= 4, "short reads ran on the calling thread: " .. (after.inline - before.inline))
  self:assert_equal(after.worker - before.worker, after.retried)
  c:close()
end)

guarded("test_a_result_of_many_rows_is_built_by_the_worker", function(self)
  local c = sqlite.connect(":memory:")
  self:assert_equal(300, c:query(recursive(300)):count())
  self:assert_equal(0, stats(c).inline)
  self:assert_equal(1, stats(c).worker)
  self:assert_equal(1, stats(c).retried)
  -- the same for the bytes of text: 100 rows of 700 bytes
  self:assert_equal(100, c:query(recursive(100, "printf('%0700d', n)")):count())
  self:assert_equal(0, stats(c).inline)
  self:assert_equal(2, stats(c).worker)
  c:close()
end)

guarded("test_everything_else_goes_to_the_worker", function(self)
  local c = sqlite.connect(":memory:")
  c:execute("CREATE TABLE t (a)")
  local cases = { "INSERT INTO t VALUES (1)", "INSERT INTO t VALUES (2) RETURNING a", "UPDATE t SET a = 3", "DELETE FROM t",
    "PRAGMA user_version", "PRAGMA journal_mode", "BEGIN", "SAVEPOINT s", "RELEASE s", "COMMIT", "ATTACH ':memory:' AS other",
    "DETACH other", "VACUUM", "CREATE TABLE u (a)", "DROP TABLE u", "REPLACE INTO t VALUES (9)",
    "WITH x(a) AS (SELECT 5) INSERT INTO t SELECT a FROM x", "SELECT * FROM pragma_table_info('t')", "EXPLAIN SELECT 1",
    "ANALYZE", "REINDEX" }
  for _, text in ipairs(cases) do
    local before = stats(c)
    -- a statement that is refused or has no effect still goes to the worker: only the count matters
    local ok = pcall(c.query, c, text)
    local after = stats(c)
    self:assert_equal(before.inline, after.inline, text .. " ran on the calling thread (ok: " .. tostring(ok) .. ")")
    self:assert_equal(before.worker + 1, after.worker, text)
  end
  c:close()
end)

guarded("test_the_option_sends_every_call_to_the_worker", function(self)
  local c = sqlite.connect({ inline = false })
  c:query("SELECT 1")
  self:assert_equal(0, stats(c).inline)
  self:assert_equal(1, stats(c).worker)
  c:close()
  local wrong = { inline = "no" } ---@type any
  self:assert_error(function() sqlite.connect(wrong) end, { class = core.ArgumentError })
end)

guarded("test_a_heavy_read_is_run_by_the_worker_and_the_reactor_keeps_ticking", function(self)
  local c = sqlite.connect(":memory:")
  local ticks, stop, longest, last = 0, false, 0, reactor.now()
  local timer = reactor.fork(function()
    while not stop do
      reactor.sleep(0.001)
      local now = reactor.now()
      longest, last = math.max(longest, now - last), now
      ticks = ticks + 1
    end
  end)
  local started = reactor.now()
  self:assert_equal(3000000, c:query(recursive(3000000, "count(*) AS c")):first().c)
  local elapsed = reactor.now() - started
  stop = true
  reactor.join(timer)
  -- A held reactor ticks once, after a gap as long as the query. The bounds are relative and low: a loaded CI runner
  -- stalls for tens of milliseconds, and the timers of Windows fire every 15.6 ms.
  self:assert_true(ticks >= 5, "ticks " .. ticks)
  self:assert_true(longest < elapsed / 2, ("the reactor was held for %g s of %g s"):format(longest, elapsed))
  self:assert_equal(1, stats(c).retried)
  self:assert_equal(1, stats(c).worker)
  self:assert_equal(0, stats(c).inline)
  c:close()
end)

guarded("test_an_interrupted_read_does_not_roll_the_transaction_back", function(self)
  local c = sqlite.connect(":memory:")
  c:execute("CREATE TABLE t (a)")
  c:execute("BEGIN")
  c:execute("INSERT INTO t VALUES (1)")
  self:assert_equal(2000000, c:query(recursive(2000000, "count(*) AS c")):first().c)
  self:assert_equal(1, stats(c).retried) -- it started on the calling thread and was interrupted there
  self:assert_equal(1, c:query("SELECT count(*) FROM t"):scalar()) -- the insertion is still there
  c:execute("COMMIT")
  self:assert_equal(1, c:query("SELECT count(*) FROM t"):scalar())
  c:close()
end)

guarded("test_a_read_that_finds_a_lock_falls_back_and_keeps_its_deadline", function(self)
  local path = os.tmpname()
  files[#files + 1] = path
  os.remove(path)
  local holder = sqlite.connect({ path = path, journal_mode = "delete" })
  holder:execute("CREATE TABLE l (a)")
  local reader = sqlite.connect({ path = path, journal_mode = "delete", busy_timeout = 5000 })
  holder:execute("BEGIN EXCLUSIVE")
  local started = reactor.now()
  self:assert_error(function()
    reactor.deadline(0.3, function() return reader:query("SELECT count(*) FROM l") end)
  end, { class = core.DeadlineExceededError })
  self:assert_true(reactor.now() - started < 1.5, "the wait for the lock was not ended")
  self:assert_equal(1, stats(reader).retried)
  holder:execute("ROLLBACK")
  holder:close()
  reader:close()
  -- the lock is gone: the read runs on the calling thread again
  local other = sqlite.connect({ path = path, journal_mode = "delete" })
  other:query("SELECT count(*) FROM l")
  self:assert_equal(1, stats(other).inline)
  other:close()
end)

guarded("test_a_lock_does_not_hold_the_reactor_for_an_inline_read", function(self)
  local path = os.tmpname()
  files[#files + 1] = path
  os.remove(path)
  local holder = sqlite.connect({ path = path, journal_mode = "delete" })
  holder:execute("CREATE TABLE l (a)")
  local reader = sqlite.connect({ path = path, journal_mode = "delete", busy_timeout = 400 })
  holder:execute("BEGIN EXCLUSIVE")
  local ticks, stop, longest, last = 0, false, 0, reactor.now()
  local timer = reactor.fork(function()
    while not stop do
      reactor.sleep(0.005)
      local now = reactor.now()
      longest, last = math.max(longest, now - last), now
      ticks = ticks + 1
    end
  end)
  self:assert_error(function() reader:query("SELECT count(*) FROM l") end, { class = sql.SerializationFailureError })
  stop = true
  reactor.join(timer)
  -- not the 80 ticks of an exact 5 ms timer (those of Windows fire every 15.6 ms). A wait on the calling thread is a
  -- gap of the whole 0.4 s, followed by the ticks of the wait of the worker: the gap is what shows it
  self:assert_true(ticks >= 10, "the reactor ticked " .. ticks .. " times while the read waited 0.4 s for the lock")
  self:assert_true(longest < 0.3, "the reactor was held for " .. longest .. " s")
  holder:execute("ROLLBACK")
  holder:close()
  reader:close()
end)

guarded("test_errors_found_on_the_calling_thread_are_the_same", function(self)
  local c = sqlite.connect(":memory:")
  self:assert_error(function() c:query("SELECT * FROM missing") end, { class = sql.SyntaxError, pattern = "no such table" })
  self:assert_error(function() c:query("SELECT $1, $2", { 1 }) end, { class = core.ArgumentError })
  self:assert_error(function() c:query("SELECT $1", { {} }) end, { class = core.ArgumentError })
  self:assert_equal(0, stats(c).retried)
  self:assert_equal(1, c:query("SELECT 1"):scalar())
  c:close()
end)

guarded("test_calls_that_wait_for_the_worker_stay_serialised_with_reads", function(self)
  local c = sqlite.connect(":memory:")
  c:execute("CREATE TABLE t (a)")
  local function work(base)
    for i = 1, 30 do
      c:execute("INSERT INTO t VALUES ($1)", { base + i })
      c:query("SELECT count(*) FROM t")
      if i % 10 == 0 then c:query(recursive(300000, "count(*)")) end
    end
  end
  reactor.join(reactor.fork(work, 0), reactor.fork(work, 100))
  self:assert_equal(60, c:query("SELECT count(*) FROM t"):scalar())
  c:close()
end)

return T
