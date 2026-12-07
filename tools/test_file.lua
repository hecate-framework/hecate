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
local main = require("hecate.test.main")
os.exit(main.run({ arg[1] }, { environment = environment }))
