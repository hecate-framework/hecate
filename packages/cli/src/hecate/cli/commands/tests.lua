-- `hecate test [paths] [--filter=<pattern>] [--case=<name>] [--tag=<tag>] [--exclude-tag=<tag>] [--jobs=<n>] [--timeout=<s>]
-- [--leaks] [--reporter=<name[:file]>] [--announce=<mode>] [--coverage=<file>] [--min-coverage=<n>]`: runs the tests of the
-- project with `hecate.test`, inside the reactor, with the dependencies of `lua_modules` and the sources of the project
-- on the module path.
global <const> require, error, ipairs, package, table, type, pcall, tostring, tonumber, math, string

local core = require("hecate.core")

local MANIFEST = "hecate.project.lua"
local DEFAULT_DIRECTORY = "tests"

---@class hecate.cli.TestDependencies
---@field fs { read: fun(path: string): string? }  reads a file, nil when it does not exist  (`fun`, not `async fun`: it runs a reactor of its own, so it is called outside `run`)
---@field run fun(main: async fun(): any): any  runs a suspending computation to completion (the reactor)
---@field load_test fun(): hecate.test  loads the test framework, after the module path is set
---@field set_module_path fun(project: string, lua: string)  puts the directories of the project on the module path of the process
---@field list_directories? fun(path: string): string[]?  the names of the directories in a directory (for `module_path` entries with `*`)
---@field add_module_directories? fun(directories: string[], native?: boolean)  puts `<directory>/?.lua` and `<directory>/?/init.lua` on the module path, or with `native` `<directory>/?.so` and `<directory>/?.dll` on the native module path
---@field start_recorder? fun(settings: hecate.test.CoverageOptions): table  creates and starts a line recorder, before the framework loads

--- The `test` command.
---@class hecate.cli.commands.test: hecate.cli.Command
---@field execute fun(context: hecate.cli.Context, dependencies: hecate.cli.TestDependencies): integer
local command = {
  name = "test",
  summary = "Run the tests of the project",
  usage = "[<file or directory>...]",
  options = {
    { name = "filter", takes_value = true, value = "pattern", summary = "Run the tests whose full name matches this Lua pattern" },
    { name = "case", takes_value = true, value = "name", repeatable = true, summary = "Run only the case with this name (repeatable)" },
    { name = "tag", takes_value = true, value = "tag", repeatable = true, summary = "Run only the tests carrying this tag (repeatable)" },
    { name = "exclude-tag", takes_value = true, value = "tag", repeatable = true, summary = "Skip the tests carrying this tag (repeatable)" },
    { name = "jobs", takes_value = true, value = "n", summary = "Run the test files in this many worker processes at once (default: one process, in order)" },
    { name = "timeout", takes_value = true, value = "seconds", summary = "Seconds a test may run before it fails" },
    { name = "leaks", summary = "Fail a test that leaves a libuv handle open" },
    { name = "reporter", takes_value = true, value = "name[:file]", repeatable = true, summary = "console, tap, junit or json, each with an optional :<file> (repeatable)" },
    { name = "announce", takes_value = true, value = "mode", summary = "Name each file (suite) or each test (test) when it starts: none, suite or test" },
    { name = "module-path", takes_value = true, value = "dir", repeatable = true, summary = "Put this directory of Lua modules on the module path, before those of the project (repeatable; `*` stands for any directory name)" },
    { name = "native-path", takes_value = true, value = "dir", repeatable = true, summary = "Put this directory of native modules on the native module path (repeatable)" },
    { name = "coverage", takes_value = true, value = "file", summary = "Record line coverage and write the LCOV report to this file" },
    { name = "coverage-include", takes_value = true, value = "pattern", summary = "Record only the sources whose path matches this Lua pattern (default /src/)" },
    { name = "coverage-exclude", takes_value = true, value = "pattern", summary = "Leave out the sources whose path matches this Lua pattern" },
    { name = "coverage-source", takes_value = true, value = "dir", repeatable = true, summary = "Count the Lua files of this directory even when no test loads them (repeatable; `*` stands for any directory name)" },
    { name = "min-coverage", takes_value = true, value = "percent", repeatable = true, summary = "Fail below this percentage, overall or for a path: 80 or packages/core/src/=90 (repeatable)" },
  },
}

--- The directories that the tests of a project need on the module path: the dependencies installed by `hecate install`,
--- then the sources of the project (`src` and the root).
---@param project string  absolute path of the project, forward slashes, no trailing slash
---@param lua string  the Lua line (`5.5`)
---@return string[] lua_paths  `?.lua` and `?/init.lua` templates, in priority order
---@return string[] native_paths  `?.so` and `?.dll` templates
function command.module_paths(project, lua)
  local tree = project .. "/lua_modules"
  local share, lib = tree .. "/share/lua/" .. lua .. "/", tree .. "/lib/lua/" .. lua .. "/"
  return {
    project .. "/src/?.lua", project .. "/src/?/init.lua",
    project .. "/?.lua", project .. "/?/init.lua",
    share .. "?.lua", share .. "?/init.lua",
  }, { lib .. "?.so", lib .. "?.dll" }
end

--- Puts the module paths of the project in front of those of the process.
---@param project string
---@param lua string
local function set_module_path(project, lua)
  local lua_paths, native_paths = command.module_paths(project, lua)
  package.path = table.concat(lua_paths, ";") .. ";" .. package.path
  package.cpath = table.concat(native_paths, ";") .. ";" .. package.cpath
end

--- The directories a `module_path` entry stands for: the entry itself, or, when a segment is `*`, every directory of that name's
--- parent (`packages/*/src` is the `src` of each package). A directory that does not exist is left out.
---@param pattern string
---@param list fun(path: string): string[]?  the names of the directories in a directory, nil when it cannot be read
---@return string[] directories
function command.expand(pattern, list)
  local results = { "" }
  for segment in pattern:gmatch("[^/]+") do
    local next_results = {}
    for _, base in ipairs(results) do
      if segment == "*" then
        local names = list(base == "" and "." or base)
        table.sort(names or {})
        for _, name in ipairs(names or {}) do next_results[#next_results + 1] = base == "" and name or (base .. "/" .. name) end
      else
        next_results[#next_results + 1] = base == "" and segment or (base .. "/" .. segment)
      end
    end
    results = next_results
  end
  if pattern:sub(1, 1) == "/" then for index, path in ipairs(results) do results[index] = "/" .. path end end
  if pattern:find("*", 1, true) then
    -- a package without that directory (a specification, no sources yet) is left out
    local existing = {}
    for _, path in ipairs(results) do if list(path) ~= nil then existing[#existing + 1] = path end end
    return existing
  end
  return results
end

--- The settings of a run: the `test` section of the project file, overridden by the flags.
---@param arguments hecate.cli.ParsedArguments
---@param section hecate.cli.ManifestTest
---@return hecate.test.RunOptions? settings
---@return string? problem
local function settings_of(arguments, section)
  local options = arguments.options
  ---@type hecate.test.RunOptions
  local settings = {
    paths = #arguments.positionals > 0 and arguments.positionals or section.paths or { DEFAULT_DIRECTORY },
    jobs = section.jobs, timeout = section.timeout, leaks = section.leaks, reporters = section.reporters,
    announce = section.announce, stages = section.stages, coverage = section.coverage,
    rerun_command = "hecate test",
  }
  local function number(name, whole)
    local value = options[name]
    if value == nil then return nil end
    local parsed = tonumber(value)
    if parsed == nil or (whole and math.type(parsed) ~= "integer") or parsed < (whole and 1 or 0) or (not whole and parsed == 0) then
      return nil, ("--%s takes %s (got '%s')"):format(name, whole and "a whole number of at least 1" or "a positive number of seconds", tostring(value))
    end
    return parsed
  end
  local jobs, problem = number("jobs", true)
  if problem then return nil, problem end
  settings.jobs = jobs or settings.jobs
  local timeout
  timeout, problem = number("timeout", false)
  if problem then return nil, problem end
  settings.timeout = timeout or settings.timeout
  settings.filter = options.filter --[[@as string?]]
  settings.cases = options.case --[[@as string[]?]]
  settings.tags = options.tag --[[@as string[]?]]
  settings.exclude_tags = options["exclude-tag"] --[[@as string[]?]]
  if options.leaks then settings.leaks = true end
  if options.announce ~= nil then settings.announce = options.announce --[[@as "none"|"suite"|"test"]] end
  if arguments.json and options.reporter ~= nil then
    return nil, "--json is --reporter json: give one of them, not both (--reporter takes a list, files included)"
  end
  if options.reporter ~= nil then settings.reporters = options.reporter --[[@as string[] ]] end
  if arguments.json then settings.reporters = { "json" } end
  local coverage = settings.coverage
  if options.coverage ~= nil or options["coverage-include"] ~= nil or options["coverage-exclude"] ~= nil
    or options["coverage-source"] ~= nil or options["min-coverage"] ~= nil then
    coverage = coverage or {}
    coverage = { lcov = coverage.lcov, include = coverage.include, exclude = coverage.exclude, sources = coverage.sources, minimum = coverage.minimum }
    if options.coverage ~= nil then coverage.lcov = options.coverage --[[@as string]] end
    if options["coverage-include"] ~= nil then coverage.include = options["coverage-include"] --[[@as string]] end
    if options["coverage-exclude"] ~= nil then coverage.exclude = options["coverage-exclude"] --[[@as string]] end
    if options["coverage-source"] ~= nil then coverage.sources = options["coverage-source"] --[[@as string[] ]] end
    if options["min-coverage"] ~= nil then coverage.minimum = nil end
    settings.coverage = coverage
  end
  return settings
end

--- A writer that gives `emit` whole lines: the context prints a line at a time, the reporters write pieces of text.
---@param emit fun(line: string)
---@return fun(text: string) write
---@return fun() flush
local function line_writer(emit)
  local pending = ""
  return function(text)
    pending = pending .. text
    while true do
      local line, rest = pending:match("^([^\n]*)\n(.*)$")
      if not line then break end
      emit(line)
      pending = rest
    end
  end, function()
    if pending ~= "" then emit(pending) pending = "" end
  end
end

--- Runs the command with the given file system, reactor and test framework.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.TestDependencies
---@return integer exit_code
function command.execute(context, dependencies)
  local text = dependencies.fs.read(MANIFEST)
  if text == nil then
    error(core.ConfigurationError({ message = MANIFEST .. " not found in the current directory: run `hecate new <name>` to create a project" }), 0)
  end
  local ok, parsed = pcall(require("hecate.cli.manifest").parse, text, MANIFEST)
  local section = (ok and parsed.test) or {}
  local settings, problem = settings_of(context.arguments, section)
  if not settings then
    context.print_error("hecate test: " .. problem)
    return 2
  end
  settings.lua = context.runtime.lua_interpreter

  local project = (context.runtime.project_dir or "."):gsub("/+$", "")
  dependencies.set_module_path(project, (context.runtime.lua_version:match("^%d+%.%d+")) or context.runtime.lua_version)
  for _, native in ipairs({ false, true }) do
    local extra = {}
    local flag = context.arguments.options[native and "native-path" or "module-path"] --[[@as string[]?]]
    local patterns = {}
    for _, pattern in ipairs(flag or {}) do patterns[#patterns + 1] = pattern end
    local configured = section.module_path
    if native then configured = section.native_path end
    for _, pattern in ipairs(configured or {}) do patterns[#patterns + 1] = pattern end
    for _, pattern in ipairs(patterns) do
      for _, directory in ipairs(command.expand(pattern, dependencies.list_directories or function() return nil end)) do
        extra[#extra + 1] = directory
      end
    end
    if #extra > 0 and dependencies.add_module_directories then dependencies.add_module_directories(extra, native) end
  end

  if settings.coverage and settings.coverage.sources then
    local sources = {}
    for _, pattern in ipairs(settings.coverage.sources) do
      for _, directory in ipairs(command.expand(pattern, dependencies.list_directories or function() return nil end)) do
        sources[#sources + 1] = directory
      end
    end
    settings.coverage.sources = sources
  end

  -- Recording must start before the framework loads (the packages it depends on run their top-level code when it is
  -- required), and only for a run in this process: workers record for themselves.
  local recorder
  local in_process = settings.jobs == nil and (settings.stages == nil or #settings.stages == 0)
  if settings.coverage and in_process and dependencies.start_recorder then
    recorder = dependencies.start_recorder(settings.coverage)
  end
  local loaded, framework = pcall(dependencies.load_test)
  if not loaded then
    if recorder then recorder:stop() end
    -- `hecate.test` is a rock of the project: without `lua_modules/` it is not there, and LuaRocks has the advice.
    local detail = type(framework) == "table" and (framework --[[@as hecate.core.Error]]).message or tostring(framework)
    error(core.ConfigurationError({
      message = "hecate.test cannot be loaded (" .. (detail:match("^[^\n]*")) .. "): the project's rocks are not installed; run `hecate install` in the project directory "
        .. "(the project needs `hecate-test` in its development dependencies)",
    }), 0)
  end
  local texts = context.arguments.options["min-coverage"] --[[@as string[]?]]
  if texts and settings.coverage then
    settings.coverage.minimum = {}
    for _, text in ipairs(texts) do
      local parsed, threshold = pcall(framework.LineCoverage.parse_threshold, text)
      if not parsed then
        if recorder then recorder:stop() end
        local failure = threshold --[[@as hecate.core.Error]]
        local reason = type(failure) == "table" and failure.context and failure.context.reason or tostring(failure)
        context.print_error("hecate test: --min-coverage: " .. tostring(reason))
        return 2
      end
      settings.coverage.minimum[#settings.coverage.minimum + 1] = threshold
    end
  end
  local write, flush = line_writer(context.print)
  local write_error, flush_error = line_writer(context.print_error)
  local code = framework.main.execute(settings, { write = write, write_error = write_error, recorder = recorder })
  flush()
  flush_error()
  return code
end

--- Runs `hecate test` with the real file system and reactor, and the `hecate.test` of the project.
---@param context hecate.cli.Context
---@return integer exit_code
function command.run(context)
  local reactor = require("hecate.reactor")
  return command.execute(context, {
    fs = { read = function(path) return reactor.run(function()
      if not reactor.fs.stat(path) then return nil end
      return reactor.fs.read_file(path)
    end) end },
    run = function(task) return reactor.run(task) end,
    set_module_path = set_module_path,
    list_directories = function(path)
      local ok, entries = pcall(function() return reactor.run(function() return reactor.fs.list(path) end) end)
      if not ok then return nil end
      local names = {}
      for _, entry in ipairs(entries) do if entry.type == "directory" then names[#names + 1] = entry.name end end
      return names
    end,
    add_module_directories = function(directories, native)
      local paths = {}
      for _, directory in ipairs(directories) do
        if native then paths[#paths + 1] = directory .. "/?.so"; paths[#paths + 1] = directory .. "/?.dll"
        else paths[#paths + 1] = directory .. "/?.lua"; paths[#paths + 1] = directory .. "/?/init.lua" end
      end
      if native then package.cpath = table.concat(paths, ";") .. ";" .. package.cpath
      else package.path = table.concat(paths, ";") .. ";" .. package.path end
    end,
    start_recorder = function(coverage)
      local recorder = require("hecate" .. ".test.line_coverage")({ include = coverage.include or "/src/", exclude = coverage.exclude })
      recorder:start()
      return recorder
    end,
    -- `hecate.test` is a rock of the project (installed in `lua_modules`), not a dependency of the CLI: it is loaded by a
    -- name built here, after the module path is set, as the generated tests do (see `templates`).
    load_test = function() local framework = require("hecate" .. ".test"); return framework end,
  })
end

return command
