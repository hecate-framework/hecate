-- End to end, on the platform that runs it: the built `hecate` executable creates a project, runs its tests, exports and
-- lints its contract, generates its unit, serves it and answers a request; the example `hello` is a project that
-- `hecate test` and `hecate contract` handle. The packages of the repository stand in for the rocks that are not
-- published yet (`link-modules`). Skipped where there is no Lua to link (the build task says why).
local test = require("hecate.test")
local util = require("lib.util")
local T = test.Case("CliEndToEndTest")

local windows = util.is_windows()
local executable -- the built executable, once

--- The executable under test, once for this file; nil when the platform has nothing to link. When `HECATE_CLI_EXE` names
--- one (CI builds it in a step of its own, so a failure of the build is that step's), this test runs it and builds
--- nothing; it never picks up an executable that nobody named, which could be a stale build of a developer's machine.
--- Without the variable it builds its own.
local function built()
  if executable ~= nil then return executable or nil end
  local named = os.getenv("HECATE_CLI_EXE")
  if named and named ~= "" then
    assert(util.exists(named), "HECATE_CLI_EXE names " .. named .. ", which does not exist")
    executable = named
    return named
  end
  local dir = ".hecate/build/cli-e2e"
  local out = dir .. "/hecate" .. (windows and ".exe" or "")
  local log, ok = util.capture(("%s tools/run.lua build-cli --output=%s 2>&1"):format(util.quote(util.interpreter()), out))
  if not ok and log:find("no Lua 5.5 with", 1, true) then executable = false return nil end
  assert(ok, log)
  executable = out
  return out
end

--- The command that runs `command` (arguments after the executable) in `directory`.
local function in_directory(directory, exe, command)
  local cd = windows and "cd /d " or "cd "
  return ("%s%s && %s %s 2>&1"):format(cd, util.quote(directory), util.quote(exe), command)
end

--- The absolute path of a repository-relative path (the commands change directory).
local function absolute(path)
  if path:find("^/") or path:find("^%a:[/\\]") then return path end -- already absolute (HECATE_CLI_EXE may name one)
  local cwd = util.capture(windows and "cd" or "pwd"):gsub("\\", "/")
  return cwd .. "/" .. path
end

--- A free TCP port of the loopback interface (the system picks it), nil when luv cannot be loaded.
local function free_port()
  local loaded, uv = pcall(require, "luv")
  if not loaded then return nil end
  local tcp = uv.new_tcp()
  tcp:bind("127.0.0.1", 0)
  local port = tcp:getsockname().port
  tcp:close()
  return port
end

--- A progress line of the serve test, shown in the log of the run (a hang on Windows shows where it stopped).
local function progress(text)
  io.stdout:write("  # serve: ", text, "\n")
  io.stdout:flush()
end

--- Copies the content of `from` into `to` (created).
local function copy_tree(from, to)
  util.mkdir(to)
  local cmd = windows and ("xcopy /E /I /Y /Q %s %s >NUL"):format(util.quote(from), util.quote(to))
    or ("cp -R %s/. %s/"):format(util.quote(from), util.quote(to))
  return os.execute(cmd) == true
end

--- Runs `body`, removes `directory` whatever happens, then re-raises what `body` raised.
local function with_cleanup(directory, body)
  local ok, err = pcall(body)
  util.remove_tree(directory)
  if not ok then error(err, 0) end
end

--- Creates a project `shop` in a temporary directory (linked to the packages of the repository), runs `body(run, project, base,
--- exe)` and removes the directory whatever happens. Each test of this file does it for itself: the watchdog of the harness
--- gives every test its own time, and a Windows process start is slow.
local function with_project(self, body, subdirectory)
  local exe = built()
  if not exe then return end
  exe = absolute(exe)
  local root = util.make_temp_dir(".hecate", "e2e")
  assert(root)
  root = absolute(root)
  local base = root
  if subdirectory then
    base = root .. "/" .. subdirectory
    assert(util.mkdir(base), "cannot create the directory " .. base)
  end
  with_cleanup(root, function()
    local function run(command, directory) return util.capture(in_directory(directory or base, exe, command)) end
    local out, ok = run("new shop")
    self:assert_true(ok, out)
    local project = base .. "/shop"
    local linked, linked_ok = util.capture(("%s tools/run.lua link-modules %s 2>&1"):format(util.quote(util.interpreter()), util.quote(project)))
    self:assert_true(linked_ok, linked)
    body(run, project, base, exe)
  end)
end

function T:test_a_new_project_runs_its_tests_in_the_process_and_with_workers()
  with_project(self, function(run, project, base)
    local out, ok = run("test", project)
    self:assert_true(ok, out)
    self:assert_true(out:find("4 passed", 1, true) ~= nil, out)

    out, ok = run("test --jobs=2", project)
    self:assert_true(ok, out)
    self:assert_true(out:find("4 passed", 1, true) ~= nil, out)

    out, ok = run("test --filter=no_such_test_exists", project)
    self:assert_true(ok, out) -- a selection that matches nothing is a warning (hecate.test: `ok` stays true), not a failure
    self:assert_true(out:find("no test matches the selection", 1, true) ~= nil, out)

    -- A project without a manifest says what to do.
    local empty = base .. "/empty"
    util.mkdir(empty)
    out, ok = run("test", empty)
    self:assert_false(ok, out)
    self:assert_true(out:find("hecate new", 1, true) ~= nil, out)

    -- A failing test makes the run fail and is reported, in the process and with workers.
    local failing = assert(io.open(project .. "/tests/failing_test.lua", "wb"))
    failing:write('local test = require("hecate.test")\nlocal T = test.Case("FailingTest")\n'
      .. "function T:test_it_fails() self:assert_equal(1, 2) end\nreturn T\n")
    failing:close()
    for _, command in ipairs({ "test", "test --jobs=2" }) do
      out, ok = run(command, project)
      self:assert_false(ok, command .. "\n" .. out)
      self:assert_true(out:find("test_it_fails", 1, true) ~= nil, command .. "\n" .. out)
    end
    os.remove(project .. "/tests/failing_test.lua")
  end)
end

function T:test_a_new_project_exports_lints_and_generates()
  with_project(self, function(run, project, base)
    -- The real probe of `doctor` asks the project (not the copy embedded in the executable) for its version of core.
    local doctor, doctor_ok = run("doctor", project)
    self:assert_true(doctor_ok, doctor)
    self:assert_true(doctor:find("executable and project are at", 1, true) ~= nil, doctor)
    local out, ok = run("contract export --output=openapi.json", project)
    self:assert_true(ok, out)
    out, ok = run("contract lint openapi.json", project)
    self:assert_true(ok, out)
    self:assert_true(out:find("0 error(s)", 1, true) ~= nil, out)

    out, ok = run("generate systemd --user=app --workers=2 --executable=/usr/local/bin/hecate", project)
    self:assert_true(ok, out)
    self:assert_true(out:find("ExecStart=", 1, true) ~= nil and out:find("serve --workers 2", 1, true) ~= nil, out)

    out, ok = run("generate systemd --output=shop.service --executable=/usr/local/bin/hecate", project)
    self:assert_true(ok, out)
    out, ok = run("generate workflow ci", project)
    self:assert_true(ok, out)
    local workflow = assert(io.open(project .. "/.github/workflows/ci.yml", "rb"))
    local workflow_text = workflow:read("a")
    workflow:close()
    self:assert_true(workflow_text:find("hecate install --frozen", 1, true) ~= nil and workflow_text:find("hecate contract lint", 1, true) ~= nil, workflow_text)
    out, ok = run("generate workflow ci", project)
    self:assert_false(ok, out) -- the file exists
    self:assert_true(out:find("--force", 1, true) ~= nil, out)
    self:assert_true(workflow_text:find('version: "%d+%.%d+%.%d+[^"]*%-1"') ~= nil, workflow_text) -- <version>-<revision>, no `v`
    self:assert_true(workflow_text:find("hecate-actions/setup@0.0.0-1", 1, true) ~= nil, workflow_text)
    out, ok = run("generate workflow ci --force", project)
    self:assert_true(ok and out:find("is unchanged", 1, true) ~= nil, out) -- the same content: no diff, no rewrite
    out, ok = run("generate workflow ci --force --doc", project)
    self:assert_true(ok and out:find("+      - name: Build the documentation", 1, true) ~= nil, out) -- the diff comes first
    out, ok = run("generate workflow contract", project)
    self:assert_true(ok, out)
    out, ok = run("generate workflow docs-pages", project)
    self:assert_true(ok, out)
    local pages = assert(io.open(project .. "/.github/workflows/docs.yml", "rb"))
    local pages_text = pages:read("a")
    pages:close()
    self:assert_true(pages_text:find("hecate doc build --yes", 1, true) ~= nil, pages_text)
    out, ok = run("new with-ci --ci github")
    self:assert_true(ok, out)
    local created = assert(io.open(base .. "/with-ci/.github/workflows/ci.yml", "rb"))
    self:assert_true(created:read("a"):find("hecate test", 1, true) ~= nil)
    created:close()
    out, ok = run("generate meta", project)
    -- `generate meta` loads the native module of `doc`, which a run builds only when `doc` is affected (CI sets
    -- HECATE_REQUIRE_DOC_NATIVE then, and the missing module is a failure); elsewhere the step is skipped.
    if not ok and out:find("hecate.doc.native is not built", 1, true) and os.getenv("HECATE_REQUIRE_DOC_NATIVE") ~= "1" then return end
    self:assert_true(ok, out)
    local meta = assert(io.open(project .. "/meta/shop.schemas.lua", "rb"))
    self:assert_true(meta:read("a"):find("---@meta shop.schemas", 1, true) ~= nil)
    meta:close()
  end)
end

--- The project lives in a directory whose name holds a space and, off Windows (the Lua of this test cannot name such a
--- directory there; the executable's own test of non-ASCII paths covers it), non-ASCII characters.
function T:test_a_project_in_a_directory_with_a_space_and_non_ascii_characters_works()
  local name = windows and "dir with space" or "dir with space caf\xC3\xA9-\xE6\x9D\x8E"
  with_project(self, function(run, project)
    local out, ok = run("test", project)
    self:assert_true(ok, out)
    self:assert_true(out:find("4 passed", 1, true) ~= nil, out)
    out, ok = run("doctor", project)
    self:assert_true(ok, out)
    out, ok = run("contract export --output=openapi.json", project)
    self:assert_true(ok, out)
    out, ok = run("contract lint openapi.json", project)
    self:assert_true(ok, out)
    out, ok = run("generate systemd --user=app --executable=/usr/local/bin/hecate", project)
    self:assert_true(ok, out)
    self:assert_true(out:find("WorkingDirectory=", 1, true) ~= nil and out:find("dir with space", 1, true) ~= nil, out)
  end, name)
end

--- A native rock builds through `hecate install` with the headers embedded in the executable (no system Lua headers needed).
--- Needs the network (LuaRocks downloads `luv`) and a C compiler and CMake; CI has both on the three platforms. Set
--- `HECATE_E2E_NO_NATIVE_BUILD=1` to skip it where they are missing.
function T:test_a_native_rock_builds_through_install_with_the_embedded_headers()
  if os.getenv("HECATE_E2E_NO_NATIVE_BUILD") == "1" then return end
  local exe = built()
  if not exe then return end
  exe = absolute(exe)
  local base = util.make_temp_dir(".hecate", "e2e")
  assert(base)
  base = absolute(base)
  with_cleanup(base, function()
    -- LuaRocks looks for `lua.h` (and, on Windows, `lua55.lib`) beside the executable and in the usual places, so an
    -- executable that sits in a build tree with the Lua of its toolchain finds them without help and the test passes where a
    -- user's machine fails (found by the exit-criterion runs on `0.1.0rc6` and `0.1.0rc7`). The executable is therefore
    -- copied into a directory of its own, with what the release archive ships beside it: on Windows `lua55.dll` and
    -- `lua55.lib`.
    local isolated = base .. "/isolated"
    if windows then
      local from = exe:match("^(.*)/[^/]*$") or "."
      local function native(path) return (path:gsub("/", "\\")) end
      os.execute(("mkdir %s"):format(util.quote(native(isolated))))
      for _, file in ipairs({ "hecate.exe", "lua55.dll", "lua55.lib" }) do
        os.execute(('copy /Y "%s" "%s" >NUL'):format(native(from .. "/" .. file), native(isolated .. "/" .. file)))
      end
      self:assert_true(util.exists(isolated .. "/hecate.exe") and util.exists(isolated .. "/lua55.lib"),
        "hecate.exe, lua55.dll and lua55.lib were not copied to " .. isolated)
      exe = isolated .. "/hecate.exe"
    else
      local copied = os.execute(("mkdir -p %s && cp %s %s/hecate && chmod +x %s/hecate"):format(util.quote(isolated), util.quote(exe), util.quote(isolated), util.quote(isolated)))
      self:assert_true(util.exists(isolated .. "/hecate"), ("the executable was not copied to %s (os.execute: %s)"):format(isolated, tostring(copied)))
      exe = isolated .. "/hecate"
    end
    -- LuaRocks also finds the headers and the library beside a `lua` that is on the PATH (the bootstrap toolchain of CI and
    -- of a developer machine puts one there): a user's clean machine has none. The PATH of this run leaves out every
    -- directory that holds a Lua or a LuaRocks.
    local separator = windows and ";" or ":"
    local kept = {}
    for directory in (os.getenv("PATH") or ""):gmatch("[^" .. separator .. "]+") do
      local has_lua = false
      for _, program in ipairs(windows and { "lua.exe", "luarocks.exe", "luarocks.bat", "lua55.dll" } or { "lua", "lua5.5", "lua5.4", "luajit", "luarocks" }) do
        if util.exists(directory .. "/" .. program) then has_lua = true end
      end
      if not has_lua then kept[#kept + 1] = directory end
    end
    local function run(command, directory)
      if windows then
        return util.capture(('cd /d %s && set "PATH=%s" && %s %s 2>&1'):format(util.quote(directory or base), table.concat(kept, separator), util.quote(exe), command))
      end
      return util.capture(("cd %s && env PATH=%s %s %s 2>&1"):format(util.quote(directory or base), util.quote(table.concat(kept, separator)), util.quote(exe), command))
    end
    local out, ok = run("new native")
    self:assert_true(ok, out)
    local project = base .. "/native"
    local manifest_path = project .. "/hecate.project.lua"
    local manifest = assert(io.open(manifest_path, "rb"))
    local text = manifest:read("a")
    manifest:close()
    -- The rocks of the framework are not published yet: the project depends on `luv` alone.
    local replaced, count = text:gsub('hecate = "[^"]*",', 'luv = ">= 1.0",', 1)
    self:assert_equal(1, count, text)
    replaced = replaced:gsub("%s*development_dependencies = %b{},", "", 1) -- hecate-test and hecate-doc are not what this test is about
    manifest = assert(io.open(manifest_path, "wb"))
    manifest:write(replaced)
    manifest:close()
    out, ok = run("install", project)
    self:assert_true(ok, out)
    self:assert_true(util.exists(project .. "/hecate.lock"), out)
    local lock = assert(io.open(project .. "/hecate.lock", "rb"))
    local lock_text = lock:read("a")
    lock:close()
    self:assert_true(lock_text:find("luv", 1, true) ~= nil, lock_text)
    self:assert_true(out:find("needs a C compiler", 1, true) == nil, out)
  end)
end

--- The status that `curl` gets from `url` (quoted by hand: `util.quote` turns the slashes into backslashes on Windows, for paths) within two seconds ("000" when nothing answers). `curl` ships with the three
--- platforms of CI and ends each attempt by itself.
local function http_status(url)
  local out = util.capture(("curl -s -o %s -w %%{http_code} --max-time 2 %s 2>&1"):format(windows and "NUL" or "/dev/null", '"' .. url .. '"'))
  return (out:match("%d%d%d"))
end

--- Starts `hecate serve --env development` (one worker, as on a developer machine) in `project` on `port`, detached from this process, its output in `log`; returns the process
--- number or nil. The test does not use the reactor for this (a server started through it left the loop of the test stuck
--- on Windows), and it does not read the number from a pipe either: the shell that starts the server keeps the pipe open
--- as long as the server lives, so the read would never end. `os.execute` has no pipe; the number goes to a file.
local function start_server(exe, project, port, log)
  local pid_file = log .. ".pid"
  os.remove(pid_file)
  if windows then
    local function lit(text) return "'" .. text:gsub("'", "''") .. "'" end
    local function native(path) return (path:gsub("/", "\\")) end
    local script = ("$env:PORT=%s; $p = Start-Process -FilePath %s -ArgumentList 'serve','--env','development' -WorkingDirectory %s -RedirectStandardOutput %s -RedirectStandardError %s -PassThru -WindowStyle Hidden; Set-Content -Path %s -Value $p.Id")
      :format(lit(tostring(port)), lit(native(exe)), lit(native(project)), lit(native(log)), lit(native(log) .. ".err"), lit(native(pid_file)))
    os.execute(("powershell -NoProfile -NonInteractive -Command \"%s\" >nul 2>&1"):format(script))
  else
    os.execute(("cd %s && PORT=%d nohup %s serve --env development > %s 2>&1 < /dev/null & echo $! > %s"):format(util.quote(project), port, util.quote(exe), util.quote(log), util.quote(pid_file)))
  end
  local handle = io.open(pid_file, "rb")
  if not handle then return nil end
  local text = handle:read("a")
  handle:close()
  return tonumber(text:match("(%d+)"))
end

--- Stops the server and what it started.
local function stop_server(pid)
  os.execute(windows and ("taskkill /T /F /PID %d >nul 2>&1"):format(pid) or ("kill %d >/dev/null 2>&1"):format(pid))
end

function T:test_a_new_project_serves_and_answers_the_health_check()
  with_project(self, function(_, project, base, exe)
    -- `hecate serve` on a free port answers the health check, and stops when it is stopped.
    local port = free_port()
    if not port then return end
    local log = base .. "/serve.log"
    local pid = start_server(exe, project, port, log)
    progress("started on port " .. port .. ", process " .. tostring(pid))
    self:assert_true(pid ~= nil, "the server did not start")
    local status
    local deadline = os.time() + 40
    local attempt = 0
    while os.time() < deadline do
      attempt = attempt + 1
      status = http_status("http://127.0.0.1:" .. port .. "/health")
      if attempt <= 3 or status == "200" then progress("attempt " .. attempt .. " -> " .. tostring(status)) end
      if status == "200" then break end
      os.execute(windows and "ping -n 2 127.0.0.1 >nul" or "sleep 1")
    end
    if status ~= "200" then
      -- What the machine shows while the server should be answering: a verbose request, the sockets, the processes.
      local url = "http://127.0.0.1:" .. port .. "/health"
      progress("curl -v:\n" .. util.capture(("curl -sv --max-time 5 -o %s %s 2>&1"):format(windows and "NUL" or "/dev/null", '"' .. url .. '"')))
      progress("sockets on the port:\n" .. util.capture(windows and ("netstat -ano | findstr :%d 2>&1"):format(port) or ("(ss -ltn 2>/dev/null || netstat -ltn 2>/dev/null) | grep %d"):format(port)))
      progress("processes:\n" .. util.capture(windows and 'tasklist /FI "IMAGENAME eq hecate.exe" 2>&1' or "ps aux | grep hecate | grep -v grep"))
    end
    stop_server(pid)
    if status ~= "200" then
      for _, path in ipairs({ log, log .. ".err" }) do
        local handle = io.open(path, "rb")
        if handle then progress("server output " .. path .. ":\n" .. handle:read("a")) handle:close() end
      end
    end
    self:assert_equal("200", status)
  end)
end

function T:test_the_hello_example_is_a_project_that_hecate_tests_and_lints()
  local exe = built()
  if not exe then return end
  exe = absolute(exe)
  -- A copy: the commands write `lua_modules` and an OpenAPI file, and must not touch the example of the repository
  -- (other tests run it at the same time).
  local base = absolute(assert(util.make_temp_dir(".hecate", "e2e-hello")))
  with_cleanup(base, function()
    local example = base .. "/hello"
    self:assert_true(copy_tree(absolute("examples/hello"), example), "cannot copy examples/hello")
    local linked, linked_ok = util.capture(("%s tools/run.lua link-modules %s 2>&1"):format(util.quote(util.interpreter()), util.quote(example)))
    self:assert_true(linked_ok, linked)
    local out, ok = util.capture(in_directory(example, exe, "test"))
    self:assert_true(ok, out)
    self:assert_true(out:find("6 passed", 1, true) ~= nil, out)
    out, ok = util.capture(in_directory(example, exe, "contract export --output=.hecate-openapi.json"))
    self:assert_true(ok, out)
    out, ok = util.capture(in_directory(example, exe, "contract lint .hecate-openapi.json"))
    self:assert_true(ok, out)
    self:assert_true(out:find("0 error(s)", 1, true) ~= nil, out)
  end)
end

function T:test_every_command_of_the_executable_is_on_the_reference_page_of_the_website()
  local exe = built()
  if not exe then return end
  exe = absolute(exe)
  local help = util.capture(util.quote(exe) .. " --help 2>&1")
  local page = assert(io.open("website/user/en/reference/cli.md", "rb"))
  local text = page:read("a")
  page:close()
  local seen = 0
  for line in help:gmatch("[^\r\n]+") do
    local name = line:match("^  (%l[%l ]-)%s%s+%u")
    if name then
      seen = seen + 1
      self:assert_true(text:find("`hecate " .. name, 1, true) ~= nil, "website/user/en/reference/cli.md does not list `hecate " .. name .. "`")
    end
  end
  self:assert_true(seen >= 18, "the commands of --help were not read: " .. seen)
end

return require("hecate.core").finalise(T)
