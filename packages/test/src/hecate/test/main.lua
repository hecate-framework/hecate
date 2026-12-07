-- Command-line entry point: runs the test files named on the command line and returns the exit status. It is what
-- the repository's tasks (`test`, `coverage`, `leaks`) call for one file, and what a script can wrap in `os.exit`.
global <const> require, type, ipairs, pairs, pcall, tonumber, tostring, io, table, math, error

local core = require("hecate.core")

--- Options of `main.run`.
---@class hecate.test.MainOptions
---@field environment? table<string, string>  the environment variables that count (`HECATE_TEST_TIMEOUT`, `HECATE_TEST_LEAKS`, `HECATE_TEST_COVERAGE`); default: none
---@field write? fun(text: string)  receives the TAP output (default `io.stdout:write`)
---@field write_error? fun(text: string)  receives the diagnostics (default `io.stderr:write`)

--- The command-line entry point of the test framework.
---@class hecate.test.main
local M = {}

local DEFAULT_TIMEOUT = 120

--- Runs the tests: everything of `run` except the coverage recording around it. Returns the exit status and the first
--- path named on the command line (the name of the coverage file).
---@param arguments string[]
---@param options hecate.test.MainOptions
---@return integer exit_code
---@return string? first_path
local function execute(arguments, options)
  local environment = options.environment or {}
  local write = options.write or function(text) io.stdout:write(text) end
  local write_error = options.write_error or function(text) io.stderr:write(text) end
  local test = require("hecate.test")
  local reactor = require("hecate.reactor")

  local parsed_ok, parsed = pcall(test.parse_arguments, arguments)
  if not parsed_ok then
    write_error((type(parsed) == "table" and (parsed --[[@as hecate.core.Error]]).message or tostring(parsed)) .. "\n")
    return 2
  end
  if #parsed.paths == 0 then
    write_error("test: no test file or directory given\n")
    return 2
  end
  local timeout = DEFAULT_TIMEOUT
  if environment.HECATE_TEST_TIMEOUT ~= nil then
    timeout = tonumber(environment.HECATE_TEST_TIMEOUT) or 0
    if not (timeout > 0 and timeout < math.huge) then
      write_error("test: HECATE_TEST_TIMEOUT must be a positive number of seconds, got '"
        .. tostring(environment.HECATE_TEST_TIMEOUT) .. "'\n")
      return 2
    end
  end

  -- Discovery suspends (it reads the file system): it runs in a reactor. Loading runs outside it: a test file may run a
  -- reactor while it loads (a fixture built at the top), and a reactor cannot start inside another.
  local files = reactor.run(function()
    local found = {}
    for _, path in ipairs(parsed.paths) do
      if path:match("%.lua$") then found[#found + 1] = path
      else for _, file in ipairs(test.discover(path)) do found[#found + 1] = file end end
    end
    return found
  end)
  local cases, problems = {}, {}
  for _, file in ipairs(files) do
    local ok, case = pcall(test.load, file)
    if ok then cases[#cases + 1] = case
    else problems[#problems + 1] = type(case) == "table" and (case --[[@as hecate.core.Error]]).message or tostring(case) end
  end
  for _, message in ipairs(problems) do write_error("test: " .. message .. "\n") end

  local runner_options = parsed.options
  runner_options.reporter = test.TapReporter({ write = write })
  runner_options.timeout = timeout
  local leaks = environment.HECATE_TEST_LEAKS
  runner_options.leaks = leaks ~= nil and leaks ~= "" and leaks ~= "0"
  local summary = test.Runner(runner_options):run(cases)
  if summary.empty and #problems == 0 then write_error("test: no test matches the selection\n") end
  return (summary.exit_code ~= 0 or #problems > 0) and 1 or 0, parsed.paths[1]
end

--- Runs the tests named by `arguments` and returns the exit status: 0 when every test passed, 1 when a test failed, a file
--- did not load or nothing ran for lack of a file, 2 for a usage error.
---
--- Arguments are those of `hecate.test.parse_arguments` (`--filter`, `--case`, `--tag`, `--exclude-tag`, then files and
--- directories). `HECATE_TEST_TIMEOUT` (seconds, default 120) bounds each test; `HECATE_TEST_LEAKS` set to anything but `0` or the empty text
--- makes a test that leaves a libuv handle open fail. `HECATE_TEST_COVERAGE` names a directory (it must exist): the lines of
--- the sources under `/packages/<name>/src/` that ran are written there as `<file>.hits`, one `path<TAB>line` per line, for the
--- `coverage` task to merge.
---@param arguments string[]
---@param options? hecate.test.MainOptions
---@return integer exit_code
function M.run(arguments, options)
  options = options or {}
  local environment = options.environment or {}
  local write_error = options.write_error or function(text) io.stderr:write(text) end
  -- Recording starts before anything else loads, `hecate.test` included: the packages it depends on (`schema`, `router`,
  -- ...) run their top-level code when it is required, and the modules of the code under test when a file requires them.
  local coverage_dir = environment.HECATE_TEST_COVERAGE
  local recorder
  if coverage_dir ~= nil and coverage_dir ~= "" then
    recorder = require("hecate.test.line_coverage")({ include = function(path)
      return path:find("^packages/[^/]+/src/") ~= nil or path:find("/packages/[^/]+/src/") ~= nil
    end })
    recorder:start()
  end
  local ok, code, first_path = pcall(execute, arguments, options)
  if recorder then
    recorder:stop()
    local lines = {}
    for path, set in pairs(recorder:hits()) do
      for line in pairs(set) do lines[#lines + 1] = path .. "\t" .. line end
    end
    table.sort(lines)
    local name = ((first_path or "none"):gsub("\\", "/"):gsub("[^%w]", "_"))
    local file, reason = io.open(coverage_dir .. "/" .. name .. ".hits", "wb")
    if not file then
      write_error("test: cannot write the coverage hits: " .. tostring(reason) .. "\n")
      return 2
    end
    file:write(table.concat(lines, "\n"), "\n")
    file:close()
  end
  if not ok then error(code, 0) end
  return code
end

return M
