-- The one function that runs the tests: for `hecate test` and for a script (`lua -e 'os.exit(require("hecate.test.main").run(arg))'`).
-- `execute` takes the settings of a run (`hecate.test.settings`) and returns the exit status; `run` reads them from command-line
-- arguments and the environment first. Whatever a CI needs from a test run is a setting of this function, so that a project
-- can do in its own CI what ours does, with Hecate alone.
global <const> require, type, ipairs, pairs, pcall, tostring, io, table, math, error, string

local core = require("hecate.core")

--- Where `execute` writes, and what it may be given.
---@class hecate.test.MainOptions
---@field environment? table<string, string>  the environment variables that count (`HECATE_TEST_JOBS`, `HECATE_TEST_TIMEOUT`, `HECATE_TEST_LEAKS`, `HECATE_TEST_COVERAGE`); default: none
---@field write? fun(text: string)  receives what the reporters without a file write (default `io.stdout:write`)
---@field write_error? fun(text: string)  receives the diagnostics (default `io.stderr:write`)
---@field recorder? hecate.test.LineCoverage  a recorder that the caller already started (before it loaded the framework), for a run in this process: `execute` stops it. Not for a run in workers

--- The entry point of the test framework.
---@class hecate.test.main
local M = {}

--- Seconds a test may run when `run` is given no timeout (the per-test limit of a script that runs one file).
M.DEFAULT_TIMEOUT = 120

local function message_of(err)
  if type(err) == "table" and type((err --[[@as hecate.core.Error]]).message) == "string" then return (err --[[@as hecate.core.Error]]).message end
  return tostring(err)
end

--- Runs the tests that `settings` describe and returns the exit status: 0 when every test passed, 1 when a test failed, a file
--- did not load or a coverage minimum was missed, 2 for settings that cannot be used.
---
--- With `jobs`, or with `stages`, the files run in worker processes (one per file); otherwise all of them in this process, one
--- after the other. The coverage report is written to `settings.coverage.lcov`, and each minimum that is not met is said and
--- makes the status 1.
---@param settings hecate.test.RunSettings
---@param options? hecate.test.MainOptions
---@return integer exit_code
function M.execute(settings, options)
  options = options or {}
  local write = options.write or function(text) io.stdout:write(text) end
  local write_error = options.write_error or function(text) io.stderr:write(text) end
  local function say(message) write_error(message .. "\n") end

  local valid, problem = pcall(require("hecate.test.settings").validate, settings)
  if not valid then say(message_of(problem)) return 2 end
  if settings.paths == nil or #settings.paths == 0 then say("test: no test file or directory given") return 2 end

  local test = require("hecate.test")
  local reactor = require("hecate.reactor")
  local built, reporter, close_reporter = pcall(test.build_reporter, settings.reporters, {
    write = write,
    console = { announce = settings.announce, rerun_command = settings.rerun_command },
  })
  if not built then say(message_of(reporter)) return 2 end

  local use_workers = settings.jobs ~= nil or (settings.stages ~= nil and #settings.stages > 0)
  local coverage = settings.coverage
  local recorder, running = options.recorder, options.recorder ~= nil and not use_workers
  if coverage and recorder == nil then
    local created, made = pcall(function() return test.LineCoverage({ include = coverage.include or "/src/", exclude = coverage.exclude }) end)
    if not created then say(message_of(made)) close_reporter() return 2 end
    recorder = made
    -- in workers the recorder only receives what they ran: this process is not the code under test
    if not use_workers then recorder:start() running = true end
  end

  local code = 0
  local function finish()
    if running and recorder then recorder:stop() end
    close_reporter()
    return code
  end

  -- Discovery suspends (it reads the file system): it runs in a reactor. Loading runs outside it: a test file may run a
  -- reactor while it loads (a fixture built at the top), and a reactor cannot start inside another.
  local found, files = pcall(reactor.run, function()
    local list = {}
    for _, path in ipairs(settings.paths) do
      if path:match("%.lua$") then list[#list + 1] = path
      else for _, file in ipairs(test.discover(path)) do list[#list + 1] = file end end
    end
    return list
  end)
  if not found then say(message_of(files)) code = 2 return finish() end

  ---@type hecate.test.RunnerOptions
  local selection = {
    filter = settings.filter, cases = settings.cases, tags = settings.tags, exclude_tags = settings.exclude_tags,
    timeout = settings.timeout, leaks = settings.leaks,
  }
  local summary
  if #files == 0 then
    say(("test: no test file found in %s (test files end in _test.lua)"):format(table.concat(settings.paths, ", ")))
  elseif use_workers then
    local ordered, plan = require("hecate.test.stages").arrange(files, settings.stages, { jobs = settings.jobs })
    ---@type hecate.test.ParallelOptions
    local options_for_workers = {
      jobs = settings.jobs or 1, stages = plan, lua = settings.lua, reporter = reporter, coverage = recorder,
      filter = settings.filter, cases = settings.cases, tags = settings.tags, exclude_tags = settings.exclude_tags,
      timeout = settings.timeout, leaks = settings.leaks,
    }
    local ran, result = pcall(reactor.run, function() return test.run_parallel(ordered, options_for_workers) end)
    if not ran then say(message_of(result)) code = 2 return finish() end
    summary = result
  else
    local cases, problems = {}, {}
    for _, file in ipairs(files) do
      local loaded, case = pcall(test.load, file)
      if loaded then cases[#cases + 1] = case else problems[#problems + 1] = message_of(case) end
    end
    for _, message in ipairs(problems) do say("test: " .. message) end
    if #problems > 0 then code = 1 end
    selection.reporter = reporter
    local ran, result = pcall(function() return test.Runner(selection):run(cases) end)
    if not ran then say(message_of(result)) code = 2 return finish() end
    summary = result
  end
  if summary then
    if summary.exit_code ~= 0 then code = 1 end
    if summary.empty and code == 0 then say("test: no test matches the selection") end
  end

  if running and recorder then recorder:stop() running = false end
  if recorder and coverage then
    for _, directory in ipairs(coverage.sources or {}) do
      local listed, sources = pcall(reactor.run, function() return require("hecate.test.discovery").sources(directory) end)
      if listed then recorder:add_sources(sources)
      else say(("test: cannot list the sources of '%s': %s"):format(directory, message_of(sources))) code = 1 end
    end
    local report = recorder:report()
    say(("coverage: %.1f%% of %d lines in %d files"):format(report.percent, report.total, #report.files))
    if coverage.lcov then
      local file, reason = io.open(coverage.lcov, "wb")
      if file then file:write(recorder:lcov()) file:close()
      else say(("test: cannot write the coverage report '%s': %s"):format(coverage.lcov, tostring(reason))) code = 1 end
    end
    for _, text in ipairs(recorder:check(coverage.minimum or {})) do say("test: " .. text) code = 1 end
    if coverage.hits_dir then
      -- what the repository's own `coverage` task merges, until `hecate test --coverage` replaces it
      local lines = {}
      for path, set in pairs(recorder:hits()) do
        for line in pairs(set) do lines[#lines + 1] = path .. "\t" .. line end
      end
      table.sort(lines)
      local name = (settings.paths[1]:gsub("\\", "/"):gsub("[^%w]", "_"))
      local file, reason = io.open(coverage.hits_dir .. "/" .. name .. ".hits", "wb")
      if file then file:write(table.concat(lines, "\n"), "\n") file:close()
      else say("test: cannot write the coverage hits: " .. tostring(reason)) code = 2 end
    end
  end
  return finish()
end

--- Runs the tests named by command-line `arguments` and returns the exit status (see `execute`). The arguments are those of
--- `hecate.test.settings.parse`; `HECATE_TEST_JOBS`, `HECATE_TEST_TIMEOUT` and `HECATE_TEST_LEAKS` of `options.environment` give
--- defaults. Unlike `hecate test`, a script gets TAP by default and a limit of `M.DEFAULT_TIMEOUT` seconds per test.
---
--- `HECATE_TEST_COVERAGE` names a directory (it must exist): the lines of the sources under `/packages/<name>/src/` that ran
--- are written there as `<file>.hits`, one `path<TAB>line` per line, for the `coverage` task of this repository to merge.
---@param arguments string[]
---@param options? hecate.test.MainOptions
---@return integer exit_code
function M.run(arguments, options)
  options = options or {}
  local environment = options.environment or {}
  local write_error = options.write_error or function(text) io.stderr:write(text) end
  local parsed, settings = pcall(require("hecate.test.settings").parse, arguments, environment)
  if not parsed then write_error(message_of(settings) .. "\n") return 2 end
  if settings.timeout == nil then settings.timeout = M.DEFAULT_TIMEOUT end
  settings.reporters = settings.reporters or { "tap" }
  local hits = environment.HECATE_TEST_COVERAGE
  if hits ~= nil and hits ~= "" then
    settings.coverage = settings.coverage or {}
    settings.coverage.hits_dir = hits
  end
  -- Recording starts before the framework loads: the packages it depends on run their top-level code when it is required.
  local recorder
  local in_process = settings.jobs == nil and (settings.stages == nil or #settings.stages == 0)
  if settings.coverage and in_process then
    -- the hits of this repository's `coverage` task: the sources of `packages/<name>/src`, with a path that may start there
    local legacy = function(path) return path:find("^packages/[^/]+/src/") ~= nil or path:find("/packages/[^/]+/src/") ~= nil end
    local created, made = pcall(require("hecate.test.line_coverage"), {
      include = settings.coverage.include or (settings.coverage.hits_dir and legacy or "/src/"), exclude = settings.coverage.exclude,
    })
    if created then recorder = made; recorder:start() end
  end
  return M.execute(settings, { write = options.write, write_error = options.write_error, recorder = recorder })
end

return M
