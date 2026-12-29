-- Memory held after many calls, successful and failing, against a real server: a leak in the native module, in the library
-- or in the Lua layer shows as growth of the process or of the Lua heap. To find where it is allocated (Linux):
-- `valgrind --leak-check=full lua <script running the same calls>`.
local test = require("hecate.test")
local reactor = require("hecate.reactor")
local postgresql = require("hecate.postgresql")
local uv = require("luv")
local T = test.Case("PostgresqlLeakTest")

local URL = os.getenv("HECATE_POSTGRESQL_URL")
local WARM_UP, ROUNDS = 500, 4000
-- A result of 100 rows of 200 bytes left behind once per round would be 80 MB.
local PROCESS_LIMIT, HEAP_LIMIT = 30 * 1024 * 1024, 2 * 1024 * 1024

local ROWS = "SELECT g, repeat('x', 200), now() FROM generate_series(1, 100) g"

local function calls(connection, round)
  assert(connection:query(ROWS):count() == 100)
  assert(connection:query("SELECT ?::int4", { round }):scalar() == round)
  assert(not pcall(connection.query, connection, "SELECT 1 / g FROM generate_series(-50, 50) g")) -- fails on the server
  assert(not pcall(connection.query, connection, "SELECT '1 day'::interval, point(1, 2)"))         -- fails in decoding
  assert(not pcall(connection.query, connection, "SELECT ?::int2", { 100000 }))                   -- fails before sending
  connection:pipeline(function(p) p:query(ROWS) p:query("SELECT nothing") end)
  local statement <close> = connection:prepare("SELECT ?::text")
  assert(statement:query({ "y" }):scalar() == "y")
  -- A new text each time: the statement cache must stay bounded.
  assert(connection:query("SELECT ?::int4 -- " .. round, { 1 }):scalar() == 1)
end

local function measure()
  collectgarbage()
  collectgarbage()
  return uv.resident_set_memory(), collectgarbage("count") * 1024
end

local function assert_stable(self, what, step)
  for round = 1, WARM_UP do step(round) end
  local process, heap = measure()
  for round = WARM_UP + 1, WARM_UP + ROUNDS do step(round) end
  local process_after, heap_after = measure()
  print(("%s: process %+.1f MB, Lua heap %+.0f KB"):format(what, (process_after - process) / 1048576, (heap_after - heap) / 1024))
  self:assert_true(process_after - process < PROCESS_LIMIT, what .. ": the process keeps growing")
  self:assert_true(heap_after - heap < HEAP_LIMIT, what .. ": the Lua heap keeps growing")
end

function T:test_queries_that_succeed_and_fail_hold_no_memory()
  if not URL then
    if os.getenv("HECATE_REQUIRE_POSTGRESQL") == "1" then self:fail("no PostgreSQL: set HECATE_POSTGRESQL_URL") end
    print("SKIP: no PostgreSQL server (HECATE_POSTGRESQL_URL)")
    return
  end
  local connection <close> = postgresql.connect(URL)
  assert_stable(self, "queries", function(round) calls(connection, round) end)
end

function T:test_opening_and_closing_sessions_holds_no_memory()
  if not URL then print("SKIP: no PostgreSQL server (HECATE_POSTGRESQL_URL)") return end
  -- Fewer rounds: each one is a login.
  local warm, rounds = WARM_UP, ROUNDS
  WARM_UP, ROUNDS = 50, 300
  assert_stable(self, "sessions", function()
    local connection <close> = postgresql.connect(URL)
    assert(connection:query("SELECT 1"):scalar() == 1)
  end)
  WARM_UP, ROUNDS = warm, rounds
end

-- The uv handles of the process and, on Linux, its file descriptors.
local function resources()
  local handles = 0
  uv.walk(function(handle) if not handle:is_closing() then handles = handles + 1 end end)
  local descriptors, directory = 0, uv.fs_scandir("/proc/self/fd")
  while directory and uv.fs_scandir_next(directory) do descriptors = descriptors + 1 end
  return handles, descriptors
end

function T:test_a_session_dropped_without_close_releases_its_streams()
  if not URL then print("SKIP: no PostgreSQL server (HECATE_POSTGRESQL_URL)") return end
  local function drop()
    local connection = postgresql.connect(URL)
    assert(connection:query("SELECT 1"):scalar() == 1)
  end
  local function settle()
    collectgarbage()
    collectgarbage()
    reactor.sleep(0.2) -- the handles close on the next turns of the loop
  end
  drop()
  settle()
  local handles, descriptors = resources()
  for _ = 1, 20 do drop() end
  settle()
  local handles_after, descriptors_after = resources()
  self:assert_equal(handles, handles_after)
  self:assert_equal(descriptors, descriptors_after)
end

function T:test_statements_never_closed_stay_within_the_cache()
  if not URL then print("SKIP: no PostgreSQL server (HECATE_POSTGRESQL_URL)") return end
  ---@diagnostic disable-next-line: missing-fields  -- the user comes from the URL
  local connection <close> = postgresql.connect(URL, { statement_cache_size = 8 })
  for i = 1, 100 do connection:prepare("SELECT ?::int4 -- " .. i) end
  -- the cache, and the few statements the library keeps to look types up
  self:assert_true(connection:query("SELECT count(*) FROM pg_prepared_statements"):scalar() < 16)
end

return require("hecate.core").finalise(T)
