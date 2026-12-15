-- pack-rock <package> [--version=<X.Y.Z[pre]-R>] [--out=<dir>] [--no-build]: the binary rock of a package that
-- has native modules (ADR 0021, OQ-41), for the platform this runs on. It builds the modules (`build-native`),
-- stages the sources (Lua and the data files of `src/`, the theme assets of `doc`), the built files and the licence page of the Rust crates (`native/LICENSES-rust.md`) under
-- `.hecate/release/rock/<package>`, writes the rockspec of the release (`lib/rockspec.binary_text`: `install.lib` and
-- `copy_directories`), and runs `luarocks make --pack-binary-rock` there. The `.rock` file lands in `--out`
-- (default `.hecate/release/rocks`) and is named by LuaRocks (`hecate-net-<version>.<platform>.rock`).
-- The version is `<VERSION>-<revision>` (`lib/release_version.lua`), default `<VERSION>-1`.
local util = require("lib.util")
local rockspec = require("lib.rockspec")
local release_version = require("lib.release_version")
local build_native = require("tasks.build_native")
local package_cli = require("tasks.package_cli")

local M = {}

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function write(path, data)
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function copy(from, to)
  local data = read(from)
  if not data then return false end
  util.mkdir(to:match("^(.*)/[^/]*$"))
  write(to, data)
  return true
end

--- The rockspec text of the release: the source rockspec with its version replaced and the binary parts added.
---@param text string  the `scm-1` rockspec
---@param version string  `X.Y.Z[pre]-R`
---@param libs table<string, string>
---@param licences string
---@return string? text
---@return string? problem
function M.release_rockspec(text, version, libs, licences)
  local patched = rockspec.binary_text(text, libs, licences)
  if not patched then return nil, "the rockspec has no build table, or installs files by hand" end
  local count
  patched, count = patched:gsub('\nversion = "scm%-1"', ('\nversion = "%s"'):format(version), 1)
  if count ~= 1 then return nil, 'the rockspec has no version = "scm-1"' end
  return patched
end

--- The staged file of a native module: `native/<file name>` (`hecate/net/tls_native` -> `native/tls_native.so`).
---@param target string
---@param extension string
---@return string module_name
---@return string relative_path
function M.staged(target, extension)
  local module = target:gsub("/", ".")
  local leaf = target:match("([^/]+)$")
  return module, ("native/%s.%s"):format(leaf, extension)
end

M.description = "pack the binary rock of a package with native modules (build-native, stage, luarocks --pack-binary-rock)"

---@param ctx { root: string, args: string[], run?: fun(cmd: string): string, boolean }
---@return table
function M.run(ctx)
  local name, version, out, build, max_glibc, musl_dir = nil, nil, nil, true, "none", nil
  for _, a in ipairs(ctx.args) do
    if a:match("^%-%-version=") then version = a:match("=(.*)$")
    elseif a:match("^%-%-out=") then out = a:match("=(.*)$")
    elseif a:match("^%-%-max%-glibc=") then max_glibc = a:match("=(.*)$")
    elseif a:match("^%-%-musl%-dir=") then musl_dir = a:match("=(.*)$")
    elseif a == "--no-build" then build = false
    elseif not name then name = a end
  end
  if not name then return { ok = false, problems = { "usage: pack-rock <package> [--version=<X.Y.Z[pre]-R>] [--out=<dir>] [--no-build] [--max-glibc=<x.y>|none] [--musl-dir=<dir>]" } } end
  if max_glibc ~= "none" and not max_glibc:match("^%d+%.%d+$") then
    return { ok = false, problems = { "--max-glibc takes a glibc version such as 2.28, or none: " .. max_glibc } }
  end
  local targets = build_native.targets(name)
  if #targets == 0 then return { ok = false, problems = { "package '" .. name .. "' has no native module" } } end
  local lockstep = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  version = version or (lockstep and (lockstep .. "-1"))
  local base = version and release_version.parse(version)
  if not base then return { ok = false, problems = { "'" .. tostring(version) .. "' is not a release version (X.Y.Z[pre]-R)" } } end
  if base ~= lockstep then return { ok = false, problems = { ("version %s does not match VERSION (%s)"):format(version, tostring(lockstep)) } } end
  local run = ctx.run or util.capture
  local function abs(path) return (path:match("^/") or path:match("^%a:[/\\]")) and path or (ctx.root .. "/" .. path) end
  if build then
    local built = build_native.run({ root = ctx.root, args = { name } })
    if not built.ok then return built end
  end
  local package_dir = ("%s/packages/%s"):format(ctx.root, name)
  local rock = name == "hecate" and "hecate" or "hecate-" .. name
  local stage = ("%s/.hecate/release/rock/%s"):format(ctx.root, name)
  util.remove_tree(stage)
  util.mkdir(stage)
  -- The Lua sources and the data files `build.install.lua` lists (theme assets): LuaRocks installs from the stage.
  for _, f in ipairs(util.walk(package_dir .. "/src", "")) do
    local relative = f:gsub("\\", "/"):sub(#package_dir + 2)
    if (relative:match("%.lua$") or rockspec.is_data_file(relative)) and not copy(package_dir .. "/" .. relative, stage .. "/" .. relative) then
      return { ok = false, problems = { "cannot copy " .. relative } }
    end
  end
  local extension = util.is_windows() and "dll" or "so"
  local luaver = _VERSION:match("%d+%.%d+")
  local libs = {}
  for _, target in ipairs(targets) do
    local module, relative = M.staged(target, extension)
    local built = ("%s/.hecate/rocks/lib/lua/%s/%s.%s"):format(ctx.root, luaver, target, extension)
    if not copy(built, stage .. "/" .. relative) then
      return { ok = false, problems = { "built module not found: " .. built .. " (run build-native " .. name .. ")" } }
    end
    libs[module] = relative
    -- The glibc floor, as for the executables: a module that needs a newer symbol version cannot be loaded on the
    -- older distributions (the check is skipped for a file that is not an ELF object, and for `none`).
    local staged = stage .. "/" .. relative
    local ok, message = package_cli.check_glibc(staged, read(staged) or "", max_glibc, run)
    if not ok then return { ok = false, problems = { rock .. ": " .. message } } end
    if musl_dir then
      -- The musl build of the module (built in Alpine, `release-linux-build.sh natives-musl`, same relative path), shipped in
      -- the same rock under `<module>_musl`: `core.require_native` falls back to it when the plain build cannot be loaded.
      -- Always a `.so`: the musl builds are Linux objects, whatever the host that packs the rock.
      local source = ("%s/%s.so"):format(abs(musl_dir), target)
      local bytes = read(source)
      if not bytes then return { ok = false, problems = { ("%s: the musl build of %s is missing: %s"):format(rock, module, source) } } end
      if bytes:sub(1, 4) ~= "\127ELF" then return { ok = false, problems = { ("%s: %s is not an ELF object"):format(rock, source) } } end
      local musl_relative = relative:gsub("%.%w+$", "_musl.so")
      write(stage .. "/" .. musl_relative, bytes)
      libs[module .. "_musl"] = musl_relative
    end
  end
  local has_rust = util.exists(package_dir .. "/native/Cargo.toml")
  if has_rust then
    if not copy(package_dir .. "/native/LICENSES-rust.md", stage .. "/licences/LICENSES-rust.md") then
      return { ok = false, problems = { rockspec.licence_page_problems(name, true, false)[1] } }
    end
  end
  -- A vendored C library (llhttp for `http`, yyjson for `json`): its licence travels with the compiled module.
  local vendored = package_dir .. "/csrc/vendor/LICENSE"
  if util.exists(vendored) then copy(vendored, stage .. "/licences/LICENSE-vendored") end
  local source = read(("%s/%s-scm-1.rockspec"):format(package_dir, rock))
  if not source then return { ok = false, problems = { "no rockspec for " .. rock } } end
  copy(ctx.root .. "/LICENSE", stage .. "/licences/LICENSE")
  local text, problem = M.release_rockspec(source, version, libs, "licences")
  if not text then return { ok = false, problems = { rock .. ": " .. problem } } end
  -- The command runs inside `stage`, and `ctx.root` may be relative: give LuaRocks the bare file name.
  -- The dependencies are other Hecate rocks, not published yet at packing time: the binary rock only records them.
  local spec_name = ("%s-%s.rockspec"):format(rock, version)
  write(stage .. "/" .. spec_name, text)
  local cd = util.is_windows() and "cd /d " or "cd "
  local cmd = ("%s%s && luarocks make --pack-binary-rock --deps-mode none %s 2>&1"):format(cd, util.quote(stage), util.quote(spec_name))
  local output, ok = run(cmd)
  if not ok then return { ok = false, problems = { "luarocks make failed:\n" .. output } } end
  local destination = out or (ctx.root .. "/.hecate/release/rocks")
  util.mkdir(destination)
  local packed = {}
  for _, f in ipairs(util.list_dir(stage)) do
    if f:match("%.rock$") then
      copy(stage .. "/" .. f, destination .. "/" .. f)
      packed[#packed + 1] = destination .. "/" .. f
    end
  end
  if #packed == 0 then return { ok = false, problems = { "luarocks produced no .rock file:\n" .. output } } end
  return { ok = true, problems = {}, data = { rocks = packed }, output = "packed " .. table.concat(packed, ", ") }
end

return M
