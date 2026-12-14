local test = require("hecate.test")
local luarocks = require("hecate.cli.luarocks")
local installer = require("hecate.cli.installer")
local T = test.Case("CliInstallerTest")

local function fake_sha(data)
  local sum = 0
  for index = 1, #data do sum = (sum * 31 + data:byte(index)) % 4294967296 end
  return string.rep(string.format("%08x", sum), 8)
end

local MANIFEST = 'return { name = "app", version = "0.1.0", dependencies = { plc = "~> 0.5" } }'
local ROCKSPEC = 'package = "plc"\nversion = "0.5-1"\nsource = { url = "git+https://example.test/plc.git" }\ndependencies = { "lua >= 5.1" }\nbuild = { type = "builtin", modules = { plc = "plc.lua" } }\n'
local ROCK_MANIFEST = 'rock_manifest = { lua = { ["plc.lua"] = "x" }, ["plc-0.5-1.rockspec"] = "y" }'

--- An in-memory file system and a runner that behaves like LuaRocks for one rock.
local function setup()
  local files = {
    ["lua_modules/lib/luarocks/rocks-5.5/plc/0.5-1/plc-0.5-1.rockspec"] = ROCKSPEC,
    ["lua_modules/lib/luarocks/rocks-5.5/plc/0.5-1/rock_manifest"] = ROCK_MANIFEST,
    ["lua_modules/share/lua/5.5/plc.lua"] = "return {}",
  }
  local calls = {}
  local function runner(_, args)
    calls[#calls + 1] = table.concat(args, " ")
    if args[3] == "build" then files[".hecate/luarocks/luarocks.lock"] = 'return { dependencies = { lua = "5.5-1", plc = "0.5-1" } }' end
    return { code = 0, stdout = args[3] == "list" and "plc\t0.5-1\tinstalled\t/x\n" or "", stderr = "" }
  end
  local fs = {
    read = function(path) return files[path] end,
    write = function(path, text) files[path] = text end,
  }
  return {
    files = files, calls = calls,
    options = function(extra)
      local options = {
        manifest_text = MANIFEST, fs = fs, work_dir = ".hecate/luarocks", tree = "lua_modules", lua = "5.5", luarocks_version = "3.13.0", sha256 = fake_sha,
        luarocks = luarocks.new({ runner = runner, tree = "lua_modules", config_dir = ".hecate/luarocks" }),
      }
      for key, value in pairs(extra or {}) do options[key] = value end
      return options
    end,
  }
end

function T:test_installs_pins_and_returns_the_lockfile()
  local world = setup()
  local result = installer.install(world.options())
  self:assert_equal(1, result.installed)
  self:assert_equal("0.5-1", result.lock.rocks.plc.version)
  self:assert_equal("files", result.lock.rocks.plc.checksum_of)
  self:assert_true(world.files[".hecate/luarocks/config.lua"] ~= nil)
  self:assert_true(world.files[".hecate/luarocks/app-0.1.0-1.rockspec"] ~= nil)
  self:assert_true(world.calls[1]:find("install --deps-only", 1, true) ~= nil)
  self:assert_true(world.calls[#world.calls]:find("build --pin --only-deps", 1, true) ~= nil)
end

function T:test_the_servers_of_the_manifest_come_before_luarocks_org_in_the_configuration()
  local world = setup()
  installer.install(world.options({ manifest_text = 'return { name = "app", version = "0.1.0", dependencies = { plc = "~> 0.5" }, rocks_servers = { "file:///srv/rocks" } }' }))
  local config = world.files[".hecate/luarocks/config.lua"]
  self:assert_true(config:find('rocks_servers = { "file:///srv/rocks", "https://luarocks.org" }', 1, true) ~= nil, config)
  local plain = setup()
  installer.install(plain.options())
  self:assert_true(plain.files[".hecate/luarocks/config.lua"]:find('rocks_servers = { "https://luarocks.org" }', 1, true) ~= nil)
end

function T:test_the_embedded_lua_headers_are_unpacked_and_named_as_lua_incdir()
  local world = setup()
  installer.install(world.options({ lua_headers = { directory = "/p/.hecate/lua/include", files = { ["lua.h"] = "/* lua.h */", ["luaconf.h"] = "/* conf */" } } }))
  self:assert_equal("/* lua.h */", world.files["/p/.hecate/lua/include/lua.h"])
  self:assert_equal("/* conf */", world.files["/p/.hecate/lua/include/luaconf.h"])
  local config = world.files[".hecate/luarocks/config.lua"]
  self:assert_true(config:find('LUA_INCDIR = "/p/.hecate/lua/include"', 1, true) ~= nil, config)
  local plain = setup()
  installer.install(plain.options())
  self:assert_true(plain.files[".hecate/luarocks/config.lua"]:find("LUA_INCDIR", 1, true) == nil)
end

function T:test_unchanged_headers_are_not_written_again()
  local world = setup()
  local headers = { directory = "/p/.hecate/lua/include", files = { ["lua.h"] = "/* lua.h */" } }
  local writes = 0
  local fs = {
    read = function(path) return world.files[path] end,
    write = function(path, text) if path:find("lua.h", 1, true) then writes = writes + 1 end; world.files[path] = text end,
  }
  installer.install(world.options({ lua_headers = headers, fs = fs }))
  installer.install(world.options({ lua_headers = headers, fs = fs }))
  self:assert_equal(1, writes)
  world.files["/p/.hecate/lua/include/lua.h"] = "/* planted */"
  installer.install(world.options({ lua_headers = headers, fs = fs }))
  self:assert_equal("/* lua.h */", world.files["/p/.hecate/lua/include/lua.h"])
end

function T:test_frozen_without_a_lockfile_stops_before_installing()
  local world = setup()
  self:assert_error(function() installer.install(world.options({ frozen = true })) end)
  self:assert_equal(0, #world.calls)
end

function T:test_frozen_accepts_what_it_locked_and_detects_a_changed_file()
  local world = setup()
  local first = installer.install(world.options())
  local again = installer.install(world.options({ frozen = true, lock_text = first.lock_text }))
  self:assert_equal(first.lock_text, again.lock_text)
  world.files["lua_modules/share/lua/5.5/plc.lua"] = "return { tampered = true }"
  local err = self:assert_error(function() installer.install(world.options({ frozen = true, lock_text = first.lock_text })) end)
  self:assert_true(tostring(err.message):find("does not match hecate.lock", 1, true) ~= nil)
  -- The check runs after the build: the message says so (S4 of the Phase 3 security review).
  self:assert_true(tostring(err.message):find("built before this check", 1, true) ~= nil)
end

function T:test_frozen_asks_luarocks_for_the_exact_locked_versions_not_the_constraints()
  local world = setup()
  local first = installer.install(world.options())
  -- The free install keeps the constraint of the manifest.
  self:assert_true(world.files[".hecate/luarocks/app-0.1.0-1.rockspec"]:find('"plc ~> 0.5"', 1, true) ~= nil)
  installer.install(world.options({ frozen = true, lock_text = first.lock_text }))
  local rockspec = world.files[".hecate/luarocks/app-0.1.0-1.rockspec"]
  self:assert_true(rockspec:find('"plc == 0.5-1"', 1, true) ~= nil, rockspec)
  self:assert_true(rockspec:find("~>", 1, true) == nil, rockspec)
end

function T:test_frozen_fails_when_the_tree_holds_a_rock_the_lock_does_not_name()
  local world = setup()
  local first = installer.install(world.options())
  world.files["lua_modules/lib/luarocks/rocks-5.5/extra/1.0-1/extra-1.0-1.rockspec"] = ROCKSPEC
  local base = world.options({ frozen = true, lock_text = first.lock_text })
  local runner_luarocks = luarocks.new({
    tree = "lua_modules", config_dir = ".hecate/luarocks",
    runner = function(_, args)
      if args[3] == "build" then world.files[".hecate/luarocks/luarocks.lock"] = 'return { dependencies = { lua = "5.5-1", plc = "0.5-1", extra = "1.0-1" } }' end
      return { code = 0, stdout = args[3] == "list" and "plc\t0.5-1\tinstalled\t/x\nextra\t1.0-1\tinstalled\t/x\n" or "", stderr = "" }
    end,
  })
  base.luarocks = runner_luarocks
  local err = self:assert_error(function() installer.install(base) end)
  self:assert_true(tostring(err.message):find("'extra' is installed but not in hecate.lock", 1, true) ~= nil, err.message)
end

return require("hecate.core").finalise(T)
