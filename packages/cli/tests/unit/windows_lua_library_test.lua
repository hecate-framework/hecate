---@diagnostic disable: need-check-nil, missing-fields  -- the tests index the variables they just asserted exist, and give a partial runtime
local test = require("hecate.test")
local project_environment = require("hecate.cli.internal.project_environment")
local T = test.Case("CliWindowsLuaLibraryTest")

local function exists_in(files)
  return function(path) return files[path] == true end
end

function T:test_the_import_library_beside_the_executable_is_given_to_luarocks_on_windows()
  -- `luv` is a source rock built against the embedded Lua: on Windows it needs `lua55.lib`, which the archive ships beside
  -- `lua55.dll` and `hecate.exe` (found by the exit-criterion run on `0.1.0rc7`).
  local variables = project_environment.lua_library_variables(
    { platform = "windows-x86_64", luarocks_program = "C:/tools/hecate/hecate.exe" },
    exists_in({ ["C:/tools/hecate/lua55.lib"] = true }))
  self:assert_equal("C:/tools/hecate", variables.LUA_LIBDIR)
  self:assert_equal("lua55.lib", variables.LUALIB)
end

function T:test_a_backslash_path_of_the_executable_is_read_too()
  local variables = project_environment.lua_library_variables(
    { platform = "windows-aarch64", luarocks_program = "C:\\tools\\hecate\\hecate.exe" },
    exists_in({ ["C:/tools/hecate/lua55.lib"] = true }))
  self:assert_equal("C:/tools/hecate", variables.LUA_LIBDIR)
end

function T:test_nothing_is_given_when_the_library_is_not_there_or_off_windows()
  self:assert_nil(project_environment.lua_library_variables(
    { platform = "windows-x86_64", luarocks_program = "C:/tools/hecate/hecate.exe" }, exists_in({})))
  self:assert_nil(project_environment.lua_library_variables(
    { platform = "linux-x86_64", luarocks_program = "/usr/local/bin/hecate" }, exists_in({ ["/usr/local/bin/lua55.lib"] = true })))
  self:assert_nil(project_environment.lua_library_variables({ platform = "windows-x86_64" }, exists_in({})), "a plain lua has no executable")
end

function T:test_building_the_real_environment_on_windows_needs_no_reactor()
  -- `real` runs before any reactor: looking for `lua55.lib` with `reactor.fs` raised "may only be called from a coroutine
  -- managed by a running reactor" in every command (found by the Windows job of the pull request that added it).
  local environment = project_environment.real({ platform = "windows-x86_64", project_dir = "C:/work/app", luarocks_program = "C:/nowhere/hecate.exe" })
  self:assert_true(environment.luarocks ~= nil)
end

return require("hecate.core").finalise(T)
