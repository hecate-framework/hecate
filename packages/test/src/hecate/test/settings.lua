-- The settings of a test run: what `hecate test` and `hecate.test.main` give to the one function that runs the tests. They
-- come from the command line (`parse`), from the environment (defaults that the flags override) and, for `hecate test`, from
-- the `test` section of the project file; `validate` checks a table built any other way.
global <const> require, type, ipairs, pairs, tonumber, tostring, error, math, string

local core = require("hecate.core")
local selection = require("hecate.test.selection")
local LineCoverage = require("hecate.test.line_coverage")

--- Coverage settings: a report file, the sources to record, and the minimums that fail the run.
---@class hecate.test.CoverageSettings
---@field lcov? string  file that receives the LCOV report
---@field include? string  Lua pattern: the sources to record (default `/src/`)
---@field exclude? string  Lua pattern: sources to leave out
---@field sources? string[]  directories whose Lua files count as known even when no test loaded them
---@field minimum? hecate.test.CoverageThreshold[]  minimum coverage, overall or by path pattern
---@field hits_dir? string  internal, for the `coverage` task of this repository until `hecate test --coverage` replaces it: a directory that receives one `<file>.hits` per run

--- The settings of a run.
---@class hecate.test.RunSettings
---@field paths string[]  test files and directories (the caller supplies a default when it is empty)
---@field filter? string
---@field cases? string[]
---@field tags? string[]
---@field exclude_tags? string[]
---@field jobs? integer  worker processes at once (default: all the files in this process, one after the other)
---@field timeout? number  seconds a test may run on the reactor clock
---@field leaks? boolean  a test that leaves a libuv handle open fails
---@field reporters? string[]  `console`, `tap`, `junit` or `json`, each with an optional `:<file>` (default `console`)
---@field announce? "none"|"suite"|"test"  name each file, or each test, when it starts (plain output only)
---@field stages? hecate.test.Stage[]  files that run together and files that run one at a time
---@field coverage? hecate.test.CoverageSettings  present when coverage is on
---@field rerun_command? string  the command that runs the tests, for the hint printed after a failure (for example `hecate test`)
---@field lua? string  the Lua interpreter that runs the workers (default: the running one)

---@class hecate.test.settings
local M = {}

local ANNOUNCE = { none = true, suite = true, test = true }

local EXTRA = {
  ["--jobs"] = { key = "jobs", kind = "value" },
  ["--timeout"] = { key = "timeout", kind = "value" },
  ["--leaks"] = { key = "leaks", kind = "flag" },
  ["--announce"] = { key = "announce", kind = "value" },
  ["--reporter"] = { key = "reporters", kind = "list" },
  ["--coverage"] = { key = "lcov", kind = "value" },
  ["--coverage-include"] = { key = "include", kind = "value" },
  ["--coverage-exclude"] = { key = "exclude", kind = "value" },
  ["--coverage-source"] = { key = "sources", kind = "list" },
  ["--min-coverage"] = { key = "minimum", kind = "list" },
}

local function refuse(message) error(core.ArgumentError("test: " .. message), 3) end

local function whole_number(text, where)
  local number = tonumber(text)
  if number == nil or math.type(number) ~= "integer" or number < 1 then
    refuse(("%s takes a whole number of at least 1, got '%s'"):format(where, tostring(text)))
  end
  return number
end

local function seconds(text, where)
  local number = tonumber(text)
  if number == nil or not (number > 0 and number < math.huge) then
    refuse(("%s takes a positive number of seconds, got '%s'"):format(where, tostring(text)))
  end
  return number
end

local function truth(text, where)
  if text == "true" or text == "1" then return true end
  if text == "false" or text == "0" or text == "" then return false end
  refuse(("%s takes true or false, got '%s'"):format(where, tostring(text)))
end

--- Reads the settings from command-line arguments and the environment. The flags are those of `hecate.test.parse_arguments`
--- (`--filter`, `--case`, `--tag`, `--exclude-tag`) and `--jobs`, `--timeout`, `--leaks`, `--reporter`, `--announce`,
--- `--coverage`, `--coverage-include`, `--coverage-exclude`, `--coverage-source`, `--min-coverage`; the other arguments are
--- paths. `HECATE_TEST_JOBS`, `HECATE_TEST_TIMEOUT` and `HECATE_TEST_LEAKS` give defaults that a flag overrides.
---
--- Raises `hecate.core.ArgumentError` naming the option or variable with the bad value.
---@param arguments string[]
---@param environment? table<string, string>
---@return hecate.test.RunSettings settings
function M.parse(arguments, environment)
  environment = environment or {}
  local parsed = selection.parse(arguments, EXTRA)
  local extra = parsed.extra
  ---@type hecate.test.RunSettings
  local settings = {
    paths = parsed.paths, filter = parsed.options.filter, cases = parsed.options.cases,
    tags = parsed.options.tags, exclude_tags = parsed.options.exclude_tags,
  }

  local jobs, jobs_where = extra.jobs, "--jobs"
  if jobs == nil and environment.HECATE_TEST_JOBS ~= nil then jobs, jobs_where = environment.HECATE_TEST_JOBS, "HECATE_TEST_JOBS" end
  if jobs ~= nil then settings.jobs = whole_number(jobs, jobs_where) end

  local timeout, timeout_where = extra.timeout, "--timeout"
  if timeout == nil and environment.HECATE_TEST_TIMEOUT ~= nil then
    timeout, timeout_where = environment.HECATE_TEST_TIMEOUT, "HECATE_TEST_TIMEOUT"
  end
  if timeout ~= nil then settings.timeout = seconds(timeout, timeout_where) end

  if extra.leaks ~= nil then settings.leaks = truth(extra.leaks, "--leaks")
  elseif environment.HECATE_TEST_LEAKS ~= nil and truth(environment.HECATE_TEST_LEAKS, "HECATE_TEST_LEAKS") then settings.leaks = true end

  if extra.announce ~= nil then
    if not ANNOUNCE[extra.announce] then refuse(("--announce takes none, suite or test, got '%s'"):format(extra.announce)) end
    settings.announce = extra.announce --[[@as "none"|"suite"|"test"]]
  end
  settings.reporters = extra.reporters --[[@as string[]?]]

  if extra.lcov or extra.include or extra.exclude or extra.sources or extra.minimum then
    ---@type hecate.test.CoverageSettings
    local coverage = {
      lcov = extra.lcov --[[@as string?]], include = extra.include --[[@as string?]], exclude = extra.exclude --[[@as string?]],
      sources = extra.sources --[[@as string[]?]],
    }
    if extra.minimum then
      coverage.minimum = {}
      for _, text in ipairs(extra.minimum --[[@as string[] ]]) do
        local threshold, reason = LineCoverage.parse_threshold(text)
        if not threshold then refuse("--min-coverage: " .. reason) end
        coverage.minimum[#coverage.minimum + 1] = threshold
      end
    end
    settings.coverage = coverage
  end
  return settings
end

local function check(condition, message) if not condition then error(core.ArgumentError("test: " .. message), 3) end end

local function list_of_text(value, name)
  check(type(value) == "table", name .. " must be a list of texts")
  for _, item in ipairs(value) do check(type(item) == "string", name .. " must be a list of texts") end
end

--- Checks settings built any other way (a project file, a script). Raises `hecate.core.ArgumentError` naming what is wrong.
---@param settings hecate.test.RunSettings
function M.validate(settings)
  check(type(settings) == "table", "settings must be a table")
  if settings.paths ~= nil then list_of_text(settings.paths, "paths") end
  if settings.jobs ~= nil then check(math.type(settings.jobs) == "integer" and settings.jobs >= 1, "jobs must be a whole number of at least 1") end
  if settings.timeout ~= nil then
    check(type(settings.timeout) == "number" and settings.timeout > 0 and settings.timeout < math.huge, "timeout must be a positive number of seconds")
  end
  if settings.leaks ~= nil then check(type(settings.leaks) == "boolean", "leaks must be a boolean") end
  if settings.announce ~= nil then check(ANNOUNCE[settings.announce], "announce must be none, suite or test") end
  if settings.reporters ~= nil then list_of_text(settings.reporters, "reporters") end
  for _, key in ipairs({ "cases", "tags", "exclude_tags" }) do
    if settings[key] ~= nil then list_of_text(settings[key], key) end
  end
  if settings.filter ~= nil then check(type(settings.filter) == "string", "filter must be a pattern") end
  if settings.stages ~= nil then require("hecate.test.stages").validate(settings.stages) end
  local coverage = settings.coverage
  if coverage ~= nil then
    check(type(coverage) == "table", "coverage must be a table")
    for _, key in ipairs({ "lcov", "include", "exclude" }) do
      if coverage[key] ~= nil then check(type(coverage[key]) == "string" and coverage[key] ~= "", "coverage." .. key .. " must be a text") end
    end
    if coverage.sources ~= nil then list_of_text(coverage.sources, "coverage.sources") end
    for _, threshold in ipairs(coverage.minimum or {}) do
      check(type(threshold) == "table" and type(threshold.percent) == "number" and threshold.percent >= 0 and threshold.percent <= 100,
        "a coverage minimum is a percentage from 0 to 100")
      check(threshold.pattern == nil or type(threshold.pattern) == "string", "the pattern of a coverage minimum must be a text")
    end
  end
end

return M
