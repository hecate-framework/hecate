local test = require("hecate.test")
local app = require("hecate.cli.app")
local test_command = require("hecate.cli.commands.tests")
local T = test.Case("CliTestCommandTest")

local runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = "/work/app" }

-- A fake of `hecate.test`: records the settings the command hands to `main.execute`.
local function fake(seen, summary)
  return {
    LineCoverage = { parse_threshold = function(text)
      local pattern, number = text:match("^(.+)=([^=]*)$")
      local percent = tonumber(number or text)
      if percent == nil then error(require("hecate.core").ArgumentError({ message = "not a threshold", context = { reason = "'" .. text .. "' is not a threshold" } }), 2) end
      return { pattern = pattern, percent = percent }
    end },
    main = { execute = function(settings, options)
      seen.settings = settings
      seen.options = options
      options.write("a line\npartial")
      options.write_error("a diagnostic\n")
      return summary or 0
    end },
  }
end

local function run(args, opts)
  opts = opts or {}
  local seen = { discovered = {} }
  local files = opts.manifest == false and {} or { ["hecate.project.lua"] = opts.manifest or "return { name = 'app' }" }
  local dependencies = {
    fs = { read = function(path) return files[path] end },
    run = function(task)
      seen.inside_reactor = true
      local result = task()
      seen.inside_reactor = false
      return result
    end,
    set_module_path = function(project, lua) seen.module_path = { project, lua } end,
    load_test = function() return fake(seen, opts.summary) end,
    start_recorder = function(coverage) seen.recorder = coverage; return { stop = function() seen.recorder_stopped = true end } end,
    list_directories = function(path) return opts.directories and opts.directories[path] end,
    add_module_directories = function(directories, native) seen[native and "native_directories" or "directories"] = directories end,
  }
  local out, err = {}, {}
  local command = setmetatable({ run = function(context) return test_command.execute(context, dependencies) end }, { __index = test_command })
  local code = app.run(args, {
    commands = { command }, runtime = runtime,
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(err, "\n"), seen, table.concat(out, "\n")
end

function T:test_the_flags_become_settings_and_the_default_directory_is_tests()
  local code, _, seen = run({ "test", "--filter=Health", "--case", "A", "--case=B", "--tag=fast", "--exclude-tag=slow",
    "--jobs=3", "--timeout=5", "--leaks", "--reporter=junit:out.xml", "--reporter=console", "--announce=test" })
  self:assert_equal(0, code)
  local settings = seen.settings
  self:assert_equal("tests", table.concat(settings.paths, ","))
  self:assert_equal("Health", settings.filter)
  self:assert_equal("A,B", table.concat(settings.cases, ","))
  self:assert_equal("fast", table.concat(settings.tags, ","))
  self:assert_equal("slow", table.concat(settings.exclude_tags, ","))
  self:assert_equal(3, settings.jobs)
  self:assert_equal(5, settings.timeout)
  self:assert_equal(true, settings.leaks)
  self:assert_equal("junit:out.xml,console", table.concat(settings.reporters, ","))
  self:assert_equal("test", settings.announce)
  self:assert_equal("hecate test", settings.rerun_command)
  self:assert_equal("/work/app 5.5", seen.module_path[1] .. " " .. seen.module_path[2])
end

function T:test_paths_are_given_as_they_are()
  local _, _, seen = run({ "test", "tests/x_test.lua", "more" })
  self:assert_equal("tests/x_test.lua,more", table.concat(seen.settings.paths, ","))
end

function T:test_the_project_file_gives_defaults_that_the_flags_override()
  local manifest = [[return { name = "app", test = {
    paths = { "spec" }, jobs = 4, timeout = 30, leaks = true, reporters = { "tap" },
    stages = { { match = "serial", jobs = 1 }, { jobs = 8 } },
    coverage = { lcov = "coverage.lcov", include = "/src/", minimum = { { percent = 80 }, { pattern = "core", percent = 90 } } },
  } }]]
  local _, _, seen = run({ "test" }, { manifest = manifest })
  local settings = seen.settings
  self:assert_equal("spec", table.concat(settings.paths, ","))
  self:assert_equal(4, settings.jobs)
  self:assert_equal(30, settings.timeout)
  self:assert_equal("tap", settings.reporters[1])
  self:assert_equal(2, #settings.stages)
  self:assert_equal("coverage.lcov", settings.coverage.lcov)
  self:assert_equal(2, #settings.coverage.minimum)
  local _, _, seen2 = run({ "test", "other", "--jobs=2", "--coverage=x.lcov" }, { manifest = manifest })
  self:assert_equal("other", seen2.settings.paths[1])
  self:assert_equal(2, seen2.settings.jobs)
  self:assert_equal("x.lcov", seen2.settings.coverage.lcov)
  self:assert_equal("/src/", seen2.settings.coverage.include)
end

function T:test_a_run_in_this_process_records_before_the_framework_loads_and_a_run_in_workers_does_not()
  local _, _, seen = run({ "test", "--coverage=c.lcov" })
  self:assert_true(seen.recorder ~= nil)
  self:assert_true(seen.options.recorder ~= nil)
  local _, _, workers = run({ "test", "--coverage=c.lcov", "--jobs=2" })
  self:assert_true(workers.recorder == nil)
  self:assert_true(workers.options.recorder == nil)
end

function T:test_minimum_coverage_flags_are_parsed_and_a_bad_one_is_refused()
  local _, _, seen = run({ "test", "--coverage=c.lcov", "--min-coverage=80", "--min-coverage=core/=90" })
  self:assert_equal(2, #seen.settings.coverage.minimum)
  self:assert_equal("core/", seen.settings.coverage.minimum[2].pattern)
  local code, err = run({ "test", "--coverage=c.lcov", "--min-coverage=lots" })
  self:assert_equal(2, code)
  self:assert_true(err:find("--min-coverage", 1, true) ~= nil, err)
end

-- Phase 3 gate (API review): `--json` is `--reporter json`; combined with `--reporter` it used to replace the list
-- silently, reporters that write to files included.
function T:test_json_and_reporter_together_are_refused_instead_of_one_replacing_the_other()
  local code, err = run({ "test", "--json", "--reporter=junit:out.xml" })
  self:assert_equal(2, code)
  self:assert_true(err:find("--json", 1, true) ~= nil and err:find("--reporter", 1, true) ~= nil, err)
  local ok_code, _, seen = run({ "test", "--json" })
  self:assert_equal(0, ok_code)
  self:assert_equal("json", table.concat(seen.settings.reporters, ","))
end

function T:test_module_path_entries_with_a_star_stand_for_each_directory()
  local manifest = "return { name = 'app', test = { module_path = { 'packages/*/src', 'tools' }, native_path = { '.hecate/rocks/lib/lua/5.5' } } }"
  local _, _, seen = run({ "test" }, { manifest = manifest, directories = { ["packages"] = { "b", "a", "c" }, ["packages/a/src"] = {}, ["packages/b/src"] = {} } })
  self:assert_equal("packages/a/src,packages/b/src,tools", table.concat(seen.directories, ","))
  self:assert_equal(".hecate/rocks/lib/lua/5.5", table.concat(seen.native_directories, ","))
end

function T:test_module_path_flags_come_before_the_project_file_ones()
  local manifest = "return { name = 'app', test = { module_path = { 'tools' } } }"
  local _, _, seen = run({ "test", "--module-path=examples/hello/src", "--native-path=rocks/lib" }, { manifest = manifest })
  self:assert_equal("examples/hello/src,tools", table.concat(seen.directories, ","))
  self:assert_equal("rocks/lib", table.concat(seen.native_directories, ","))
end

function T:test_coverage_flags_and_sources_with_a_star()
  local _, _, seen = run({ "test", "--coverage=c.lcov", "--coverage-include=/src/", "--coverage-exclude=gen", "--coverage-source=packages/*/src" },
    { directories = { ["packages"] = { "b", "a", "c" }, ["packages/a/src"] = {}, ["packages/b/src"] = {} } })
  local coverage = seen.settings.coverage
  self:assert_equal("/src/", coverage.include)
  self:assert_equal("gen", coverage.exclude)
  self:assert_equal("packages/a/src,packages/b/src", table.concat(coverage.sources, ","))
end

function T:test_the_output_of_the_framework_reaches_the_terminal_a_line_at_a_time()
  local code, err, _, out = run({ "test" })
  self:assert_equal(0, code)
  self:assert_equal("a diagnostic", err)
  self:assert_equal("a line\npartial", out)
end

function T:test_the_exit_status_of_the_framework_is_the_one_of_the_command()
  self:assert_equal(1, (run({ "test" }, { summary = 1 })))
  self:assert_equal(2, (run({ "test" }, { summary = 2 })))
end

function T:test_a_project_without_its_rocks_is_told_to_install_them()
  local out, err = {}, {}
  local command = setmetatable({ run = function(context)
    return test_command.execute(context, {
      fs = { read = function() return "return { name = 'x' }" end },
      run = function(task) return task() end,
      set_module_path = function() end,
      load_test = function() error("module 'hecate.test' not found:\n\tno file 'x'", 0) end,
    })
  end }, { __index = test_command })
  local code = app.run({ "test" }, {
    commands = { command }, runtime = runtime,
    write = function(text) out[#out + 1] = text end, write_error = function(text) err[#err + 1] = text end,
  })
  self:assert_equal(1, code)
  local text = table.concat(err, "\n")
  self:assert_true(text:find("hecate install", 1, true) ~= nil, text)
  self:assert_true(text:find("no file 'x'", 1, true) == nil, text)
end

function T:test_outside_a_project_fails_with_the_way_out()
  local code, err = run({ "test" }, { manifest = false })
  self:assert_equal(1, code)
  self:assert_true(err:find("hecate new", 1, true) ~= nil, err)
end

function T:test_bad_numbers_are_refused()
  for _, bad in ipairs({ "--jobs=0", "--jobs=-2", "--jobs=1.5", "--jobs=many", "--timeout=0", "--timeout=soon" }) do
    local code, err = run({ "test", bad })
    self:assert_equal(2, code, bad)
    self:assert_true(err:find(bad:match("^%-%-%a+"), 1, true) ~= nil, err)
  end
end

function T:test_module_paths_put_the_project_before_its_dependencies()
  local lua_paths, native_paths = test_command.module_paths("/p", "5.5")
  self:assert_equal("/p/src/?.lua", lua_paths[1])
  self:assert_equal("/p/lua_modules/share/lua/5.5/?/init.lua", lua_paths[#lua_paths])
  self:assert_equal("/p/lua_modules/lib/lua/5.5/?.so", native_paths[1])
end

return require("hecate.core").finalise(T)
