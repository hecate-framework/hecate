local test = require("hecate.test")
local app = require("hecate.cli.app")
local real = require("hecate.reactor")
local run_command = require("hecate.cli.commands.run")
local T = test.Case("CliRunCommandTest")
T.synchronous = true -- its tests run a reactor themselves, which cannot nest in the reactor of a test

local runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = "/work/app", lua_interpreter = "/usr/bin/lua5.5" }

local MANIFEST = 'return { name = "app", scripts = { seed = "scripts/seed.lua", escape = "../outside.lua", absolute = "/etc/x.lua", gone = "scripts/gone.lua" } }'

--- The real reactor with a fake process (it exits with `exit_code` at once) and fake signals.
local function setup(files, exit_code)
  local calls = { spawned = {}, closed = false }
  local reactor = setmetatable({
    spawn = function(program, args, options)
      calls.spawned[#calls.spawned + 1] = { program = program, args = args, options = options }
      local child = { status = { code = exit_code or 0, signal = 0 } }
      function child:wait() return self.status end
      function child:kill() end
      return child
    end,
    watch_signals = function(...)
      calls.signals = { ... }
      return { wait = function() while true do real.sleep(1) end end, close = function() calls.closed = true end }
    end,
  }, { __index = real })
  return calls, {
    read = function(path) return files[path] end,
    exists = function(path) return files[path] ~= nil end,
    run = function(task) return real.run(task) end,
    reactor = reactor,
    interpreter = "lua",
    windows = false,
  }
end

local function run(args, dependencies, rt)
  local out, err = {}, {}
  local wrapped = setmetatable({ run = function(context) return run_command.execute(context, dependencies) end }, { __index = run_command })
  local code = app.run(args, {
    commands = { wrapped }, runtime = rt or runtime,
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(out, "\n"), table.concat(err, "\n")
end

local PROJECT = {
  ["/work/app/hecate.project.lua"] = MANIFEST,
  ["/work/app/scripts/seed.lua"] = "-- seed",
  ["/work/app/tools/once.lua"] = "-- once",
}

function T:test_a_script_of_the_manifest_runs_in_the_project_with_its_arguments_and_exit_code()
  local calls, dependencies = setup(PROJECT, 3)
  local code = run({ "run", "seed", "--", "--count", "5" }, dependencies)
  self:assert_equal(3, code)
  self:assert_equal(1, #calls.spawned)
  local spawned = calls.spawned[1]
  self:assert_equal("lua", spawned.program)
  self:assert_equal("scripts/seed.lua,--count,5", table.concat(spawned.args, ","))
  self:assert_equal("/work/app", spawned.options.cwd)
  self:assert_true(spawned.options.env.LUA_PATH:find("/work/app/lua_modules/share/lua/5.5/?.lua", 1, true) ~= nil)
  self:assert_true(calls.closed)
  self:assert_equal("sigint,sigterm", table.concat(calls.signals, ","))
  self:assert_true(spawned.options.own_group == true, "the script must be spawned with own_group = true: Ctrl+C reaches only this process")
end

function T:test_env_reaches_the_script_as_hecate_env()
  local files = { ["/work/app/hecate.project.lua"] = MANIFEST, ["/work/app/scripts/seed.lua"] = true }
  local calls, dependencies = setup(files)
  local code = run({ "run", "scripts/seed.lua", "--env=development" }, dependencies)
  self:assert_equal(0, code)
  self:assert_equal("development", calls.spawned[1].options.env.HECATE_ENV)
  local _, other = setup(files)
  self:assert_equal(2, (run({ "run", "scripts/seed.lua", "--env=a b" }, other)))
end

function T:test_a_lua_file_of_the_project_runs_by_its_path()
  local calls, dependencies = setup(PROJECT)
  self:assert_equal(0, (run({ "run", "tools/once.lua" }, dependencies)))
  self:assert_equal("tools/once.lua", calls.spawned[1].args[1])
end

function T:test_the_lua_extension_ignores_case_where_the_file_system_does()
  local manifest = { scripts = {} }
  local run_command = require("hecate.cli.commands.run")
  self:assert_equal("tools/ONCE.LUA", (run_command._resolve(manifest, "tools/ONCE.LUA", "darwin-aarch64")))
  self:assert_equal("tools/Once.Lua", (run_command._resolve(manifest, "tools/Once.Lua", "windows-x86_64")))
  self:assert_equal(nil, (run_command._resolve(manifest, "tools/ONCE.LUA", "linux-x86_64")))
  self:assert_equal(nil, (run_command._resolve(manifest, "tools/ONCE.LUA")))
end

function T:test_what_cannot_run_says_why()
  local function fails(args, fragment, files)
    local calls, dependencies = setup(files or PROJECT)
    local code, _, err = run(args, dependencies)
    self:assert_equal(1, code)
    self:assert_true(err:find(fragment, 1, true) ~= nil, err)
    self:assert_equal(0, #calls.spawned)
  end
  fails({ "run", "unknown" }, "'unknown' is not a script of hecate.project.lua (scripts: absolute, escape, gone, seed)")
  fails({ "run", "escape" }, "leaves the project")
  fails({ "run", "absolute" }, "leaves the project")
  fails({ "run", "gone" }, "scripts/gone.lua not found")
  fails({ "run", "seed" }, "hecate new", { ["/work/app/scripts/seed.lua"] = "-- seed" })
  fails({ "run", "x" }, "declares no `scripts`", { ["/work/app/hecate.project.lua"] = 'return { name = "app" }' })
end

function T:test_no_script_is_a_usage_error_that_shows_how_arguments_are_given()
  local _, dependencies = setup(PROJECT)
  local code, _, err = run({ "run" }, dependencies)
  self:assert_equal(2, code)
  self:assert_true(err:find("hecate run seed -- --count 5", 1, true) ~= nil, err)
end

function T:test_a_script_stays_inside_the_project()
  self:assert_true(run_command.inside_project("scripts/seed.lua"))
  self:assert_true(run_command.inside_project("a/b/../c.lua") == false)
  for _, bad in ipairs({ "", "/etc/x", "\\x", "C:/x", "../x", "a/../../x" }) do self:assert_false(run_command.inside_project(bad), bad) end
end

function T:test_a_symbolic_link_that_leaves_the_project_is_refused()
  -- The paths are the canonical ones the real `realpath` would give: `scripts` is a link to a directory outside the project.
  local resolved = { ["/work/app"] = "/work/app", ["/work/app/scripts/seed.lua"] = "/elsewhere/seed.lua", ["/work/app/tools/once.lua"] = "/work/app/tools/once.lua" }
  local _, dependencies = setup(PROJECT)
  dependencies.realpath = function(path) return resolved[path] end
  local code, _, err = run({ "run", "seed" }, dependencies)
  self:assert_equal(1, code)
  self:assert_true(err:find("leaves the project", 1, true) ~= nil, err)
  self:assert_true(err:find("symbolic link", 1, true) ~= nil, err)
  -- A script that really is inside runs, and so does one whose project directory is itself reached through a link.
  local calls, ok_dependencies = setup(PROJECT)
  ok_dependencies.realpath = function(path) return ({ ["/work/app"] = "/data/app", ["/work/app/tools/once.lua"] = "/data/app/tools/once.lua" })[path] end
  self:assert_equal(0, (run({ "run", "tools/once.lua" }, ok_dependencies)))
  self:assert_equal(1, #calls.spawned)
  -- A sibling directory with the same prefix is not inside (`/work/app2` against `/work/app`).
  local _, sibling = setup(PROJECT)
  sibling.realpath = function(path) return ({ ["/work/app"] = "/work/app", ["/work/app/scripts/seed.lua"] = "/work/app2/seed.lua" })[path] end
  self:assert_equal(1, (run({ "run", "seed" }, sibling)))
end

function T:test_a_real_symbolic_link_is_followed_by_the_check()
  local uv = require("luv")
  local base = uv.os_tmpdir() .. "/hecate-cli-run-" .. uv.os_getpid()
  local project, outside = base .. "/project", base .. "/outside"
  assert(uv.fs_mkdir(base, 448)); assert(uv.fs_mkdir(project, 448)); assert(uv.fs_mkdir(outside, 448))
  assert(io.open(outside .. "/seed.lua", "wb")):close()
  assert(io.open(project .. "/real.lua", "wb")):close()
  local linked = uv.fs_symlink(outside, project .. "/scripts", { dir = true, junction = true })
  local ok, failure = pcall(function()
    local resolve = function(path) return real.run(function() local found, value = pcall(real.fs.realpath, path); return found and value or nil end) end
    local function inside(path) return run_command.resolves_inside_project(project, path, function(target) return resolve(target) end) end
    self:assert_true(inside("real.lua"))
    self:assert_true(inside("missing.lua")) -- nothing to follow: the existence check says what is wrong
    if linked then self:assert_false(inside("scripts/seed.lua")) end -- a link needs a privilege on Windows: skipped without it
  end)
  uv.fs_unlink(project .. "/scripts"); uv.fs_rmdir(project .. "/scripts")
  os.remove(project .. "/real.lua"); os.remove(outside .. "/seed.lua")
  uv.fs_rmdir(project); uv.fs_rmdir(outside); uv.fs_rmdir(base)
  if not ok then error(failure, 0) end
end

function T:test_a_script_that_starts_with_a_dash_is_not_taken_for_an_option_of_the_interpreter()
  local files = { ["/work/app/hecate.project.lua"] = 'return { name = "app", scripts = { odd = "-e.lua" } }', ["/work/app/-e.lua"] = "-- odd" }
  local calls, dependencies = setup(files)
  self:assert_equal(0, (run({ "run", "odd", "--", "x" }, dependencies)))
  self:assert_equal("./-e.lua,x", table.concat(calls.spawned[1].args, ","))
end

function T:test_the_executable_runs_a_script_in_interpreter_mode()
  local calls, dependencies = setup(PROJECT)
  dependencies.interpreter_arguments = { "--lua" }
  run({ "run", "seed", "--", "x" }, dependencies)
  self:assert_equal("--lua,scripts/seed.lua,x", table.concat(calls.spawned[1].args, ","))
end

return require("hecate.core").finalise(T)
