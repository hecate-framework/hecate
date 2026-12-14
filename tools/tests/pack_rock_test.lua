local test = require("hecate.test")
local util = require("lib.util")
local task = require("tasks.pack_rock")
local T = test.Case("PackRockTest")

local ROCKSPEC = 'rockspec_format = "3.0"\npackage = "hecate-net"\nversion = "scm-1"\n\nbuild = {\n  type = "builtin",\n  modules = {\n    ["hecate.net"] = "src/hecate/net/init.lua",\n  },\n}\n'

local function write(path, data)
  util.mkdir(path:match("^(.*)/[^/]*$"))
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end
local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("a")
  f:close()
  return d
end

function T:set_up()
  local root = assert(util.make_temp_dir(".hecate/tmp", "pack-rock-test"))
  self.root = root
  write(root .. "/VERSION", "1.2.3\n")
  write(root .. "/LICENSE", "MIT License\n")
  write(root .. "/packages/net/hecate-net-scm-1.rockspec", ROCKSPEC)
  write(root .. "/packages/net/src/hecate/net/init.lua", "return {}\n")
  write(root .. "/packages/net/native/Cargo.toml", "[package]\n")
  write(root .. "/packages/net/native/LICENSES-rust.md", "licences of the crates\n")
  local ext = util.is_windows() and "dll" or "so"
  write(("%s/.hecate/rocks/lib/lua/%s/hecate/net/tls_native.%s"):format(root, _VERSION:match("%d+%.%d+"), ext), "binary")
  self.commands = {}
  -- LuaRocks is faked: it writes the `.rock` file a real run would.
  self.run = function(cmd)
    self.commands[#self.commands + 1] = cmd
    write(root .. "/.hecate/release/rock/net/hecate-net-1.2.3-1.test.rock", "rock")
    return "packed", true
  end
end

function T:tear_down() util.remove_tree(self.root) end

function T:test_it_stages_the_rock_and_packs_it()
  local report = task.run({ root = self.root, args = { "net", "--no-build" }, run = self.run })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal(1, #self.commands)
  self:assert_true(self.commands[1]:find("luarocks make --pack-binary-rock --deps-mode none", 1, true) ~= nil)
  local stage = self.root .. "/.hecate/release/rock/net"
  local spec = read(stage .. "/hecate-net-1.2.3-1.rockspec") or ""
  self:assert_true(spec:find('version = "1.2.3-1"', 1, true) ~= nil)
  self:assert_true(spec:find('["hecate.net.tls_native"] = "native/tls_native.', 1, true) ~= nil)
  self:assert_equal("licences of the crates\n", read(stage .. "/licences/LICENSES-rust.md"))
  self:assert_equal("MIT License\n", read(stage .. "/licences/LICENSE"))
  self:assert_equal("return {}\n", read(stage .. "/src/hecate/net/init.lua"))
  self:assert_equal("rock", read(self.root .. "/.hecate/release/rocks/hecate-net-1.2.3-1.test.rock"))
end

function T:test_the_licence_of_the_vendored_c_library_ships_in_the_rock()
  -- `http` and `json` vendor a C library (llhttp, yyjson) whose licence asks to travel with the compiled module.
  write(self.root .. "/packages/net/csrc/vendor/LICENSE", "MIT License of the library\n")
  local report = task.run({ root = self.root, args = { "net", "--no-build" }, run = self.run })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  self:assert_equal("MIT License of the library\n", read(self.root .. "/.hecate/release/rock/net/licences/LICENSE-vendored"))
end

function T:test_the_glibc_floor_refuses_a_module_that_needs_a_newer_glibc()
  -- The Linux binary rocks are built in AlmaLinux 8 (glibc 2.28, as the executables): a module that needs a newer symbol
  -- version cannot be loaded on the older distributions, and the rock must not ship.
  local ext = util.is_windows() and "dll" or "so"
  write(("%s/.hecate/rocks/lib/lua/%s/hecate/net/tls_native.%s"):format(self.root, _VERSION:match("%d+%.%d+"), ext), "\127ELF module")
  local function with(version)
    return function(cmd)
      if cmd:find("objdump", 1, true) then return "0000 g DF .text 0000 (GLIBC_" .. version .. ") memcpy", true end
      return self.run(cmd)
    end
  end
  local newer = task.run({ root = self.root, args = { "net", "--no-build", "--max-glibc=2.28" }, run = with("2.34") })
  self:assert_false(newer.ok)
  self:assert_true(newer.problems[1]:find("2.34", 1, true) ~= nil and newer.problems[1]:find("2.28", 1, true) ~= nil, newer.problems[1])
  local older = task.run({ root = self.root, args = { "net", "--no-build", "--max-glibc=2.28" }, run = with("2.17") })
  self:assert_true(older.ok, table.concat(older.problems, "\n"))
  local none = task.run({ root = self.root, args = { "net", "--no-build" }, run = with("2.34") })
  self:assert_true(none.ok, "no floor unless asked")
  local bad = task.run({ root = self.root, args = { "net", "--no-build", "--max-glibc=old" }, run = with("2.17") })
  self:assert_false(bad.ok)
end

function T:test_the_musl_build_of_each_module_ships_beside_the_glibc_one()
  -- LuaRocks names the Linux rocks `linux-<cpu>` whatever the libc: the rock holds both builds, `<module>.so` and
  -- `<module>_musl.so`, and `core.require_native` chooses (OQ-166).
  write(self.root .. "/musl/hecate/net/tls_native.so", "\127ELF musl build")
  local report = task.run({ root = self.root, args = { "net", "--no-build", "--musl-dir=musl" }, run = self.run })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local stage = self.root .. "/.hecate/release/rock/net"
  self:assert_equal("\127ELF musl build", read(stage .. "/native/tls_native_musl.so"))
  local spec = read(stage .. "/hecate-net-1.2.3-1.rockspec") or ""
  self:assert_true(spec:find('["hecate.net.tls_native"] = "native/tls_native.', 1, true) ~= nil, spec)
  self:assert_true(spec:find('["hecate.net.tls_native_musl"] = "native/tls_native_musl.so"', 1, true) ~= nil, spec)
end

function T:test_a_missing_or_foreign_musl_build_is_refused()
  local missing = task.run({ root = self.root, args = { "net", "--no-build", "--musl-dir=musl" }, run = self.run })
  self:assert_false(missing.ok)
  self:assert_true(missing.problems[1]:find("musl", 1, true) ~= nil, missing.problems[1])
  write(self.root .. "/musl/hecate/net/tls_native.so", "MZ not an ELF object")
  local foreign = task.run({ root = self.root, args = { "net", "--no-build", "--musl-dir=musl" }, run = self.run })
  self:assert_false(foreign.ok)
  self:assert_true(foreign.problems[1]:find("ELF", 1, true) ~= nil, foreign.problems[1])
end

function T:test_the_data_files_of_src_are_staged_and_installed_with_the_built_modules()
  -- Theme assets of `doc`: LuaRocks installs `build.install.lua` files at the place of the modules (the stage copied
  -- the Lua sources only, so the rock of 0.1.0rc4 held no asset).
  local spec_with_data = ROCKSPEC:gsub("\n}\n$", '\n  install = {\n    lua = {\n      ["hecate.net.assets.theme_css"] = "src/hecate/net/assets/theme.css",\n    },\n  },\n}\n')
  write(self.root .. "/packages/net/hecate-net-scm-1.rockspec", spec_with_data)
  write(self.root .. "/packages/net/src/hecate/net/assets/theme.css", "body { color: black }\n")
  write(self.root .. "/packages/net/src/hecate/net/assets/fonts/a.woff2", "\0\1binary\255")
  write(self.root .. "/packages/net/src/hecate/net/assets/.hidden", "no")
  local report = task.run({ root = self.root, args = { "net", "--no-build" }, run = self.run })
  self:assert_true(report.ok, table.concat(report.problems, "\n"))
  local stage = self.root .. "/.hecate/release/rock/net"
  self:assert_equal("body { color: black }\n", read(stage .. "/src/hecate/net/assets/theme.css"))
  self:assert_equal("\0\1binary\255", read(stage .. "/src/hecate/net/assets/fonts/a.woff2"), "bytes are copied unchanged")
  self:assert_nil(read(stage .. "/src/hecate/net/assets/.hidden"), "hidden files are not staged")
  local spec = read(stage .. "/hecate-net-1.2.3-1.rockspec") or ""
  self:assert_true(spec:find('["hecate.net.assets.theme_css"] = "src/hecate/net/assets/theme.css"', 1, true) ~= nil, spec)
  self:assert_true(spec:find('["hecate.net.tls_native"] = "native/tls_native.', 1, true) ~= nil, spec)
  local parsed = assert(load(spec .. "\nreturn build", "rockspec", "t", setmetatable({}, { __index = _G })))()
  self:assert_equal("src/hecate/net/assets/theme.css", parsed.install.lua["hecate.net.assets.theme_css"])
end

function T:test_a_version_that_differs_from_the_version_file_is_refused()
  local report = task.run({ root = self.root, args = { "net", "--no-build", "--version=9.9.9-1" }, run = self.run })
  self:assert_false(report.ok)
  self:assert_equal(0, #self.commands)
end

function T:test_a_package_without_native_module_is_refused()
  local report = task.run({ root = self.root, args = { "core", "--no-build" }, run = self.run })
  self:assert_false(report.ok)
end

function T:test_a_missing_licence_page_is_refused()
  os.remove(self.root .. "/packages/net/native/LICENSES-rust.md")
  local report = task.run({ root = self.root, args = { "net", "--no-build" }, run = self.run })
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("LICENSES-rust.md", 1, true) ~= nil)
end

function T:test_a_missing_built_module_is_refused()
  util.remove_tree(self.root .. "/.hecate/rocks")
  local report = task.run({ root = self.root, args = { "net", "--no-build" }, run = self.run })
  self:assert_false(report.ok)
end

return require("hecate.core").finalise(T)
