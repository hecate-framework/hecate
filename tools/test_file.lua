-- Runs one *_test.lua file under `hecate.test` and prints TAP lines. Usage: lua test_file.lua <file> <src-path>...
-- It is the counterpart of `tools/harness/run_file.lua` for the files written for `hecate.test`; the `test`,
-- `coverage` and `leaks` tasks pick the runner of each file. The environment variables (`HECATE_TEST_TIMEOUT`,
-- `HECATE_TEST_LEAKS`, `HECATE_TEST_COVERAGE`) are read here and handed to `hecate.test.main`.
local tools_dir = arg[0]:gsub("\\", "/"):match("^(.*)/[^/]*$") or "."
local version = _VERSION:match("%d+%.%d+")
-- Project-local LuaRocks trees (native rocks such as luv), as `harness/run_file.lua` does.
for _, tree in ipairs({ "/.hecate/rocks", "/spikes/rocks" }) do
  local base = tools_dir .. "/.." .. tree
  package.path = base .. "/share/lua/" .. version .. "/?.lua;" .. base .. "/share/lua/" .. version
    .. "/?/init.lua;" .. package.path
  package.cpath = base .. "/lib/lua/" .. version .. "/?.so;" .. base .. "/lib/lua/" .. version
    .. "/?.dll;" .. package.cpath
end
for i = 2, #arg do package.path = arg[i] .. "/?.lua;" .. arg[i] .. "/?/init.lua;" .. package.path end

local environment = {}
for _, name in ipairs({ "HECATE_TEST_TIMEOUT", "HECATE_TEST_LEAKS", "HECATE_TEST_COVERAGE" }) do
  environment[name] = os.getenv(name)
end

-- Watchdog (the one of the bootstrap harness, whose job it takes over): the runner ends a test that suspends too long
-- (`HECATE_TEST_TIMEOUT`), but it cannot interrupt a test that never suspends, and a hung test would block the job until
-- CI cancels it. The process ends with status 124 when no result has been written for the limit plus a grace period
-- (the runner's own timeout wins when it can): a count hook on the main thread and on every coroutine catches a loop in
-- Lua, a `luv` timer a wait inside the event loop. A blocking system call is caught by neither (the job-level timeout
-- of CI covers it), and line recording (`HECATE_TEST_COVERAGE`) replaces the count hook, so a loop in Lua is then caught
-- by CI only.
local limit = tonumber(environment.HECATE_TEST_TIMEOUT) or 120
local grace = 2
local deadline, last = os.time() + limit + grace, "the start of the file"
local function expire()
  io.stdout:write(("not ok - %s\n  # timed out: no test finished within %s seconds after %s (HECATE_TEST_TIMEOUT)\n")
    :format(arg[1], limit + grace, last))
  io.stdout:flush()
  os.exit(124)
end
local function check() if os.time() > deadline then expire() end end
local has_luv, uv = pcall(require, "luv")
local timer = has_luv and uv.new_timer() or nil
local function rearm()
  deadline = os.time() + limit + grace
  if timer then
    timer:stop()
    timer:start((limit + grace) * 1000, 0, expire)
  end
end
if timer then timer:unref() end
rearm()
debug.sethook(check, "", 1000000)
local create, wrap = coroutine.create, coroutine.wrap
---@diagnostic disable-next-line: duplicate-set-field
coroutine.create = function(f)
  local co = create(f)
  debug.sethook(co, check, "", 1000000)
  return co
end
---@diagnostic disable-next-line: duplicate-set-field
coroutine.wrap = function(f)
  local co = coroutine.create(f)
  return function(...)
    local results = table.pack(coroutine.resume(co, ...))
    if not results[1] then error(results[2], 0) end
    return table.unpack(results, 2, results.n)
  end
end

local main = require("hecate.test.main")
local code = main.run({ arg[1] }, {
  environment = environment,
  write = function(text)
    io.stdout:write(text)
    io.stdout:flush()
    local name = text:match("^n?o?t? ?ok %d+ %- ([^\n]*)")
    if name then last, deadline = name, os.time() + limit + grace; rearm() end
  end,
})
coroutine.create, coroutine.wrap = create, wrap
os.exit(code)
