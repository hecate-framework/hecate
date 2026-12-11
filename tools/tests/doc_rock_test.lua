-- The rock `hecate-doc` ships its theme assets: `luarocks make` of the rockspec installs the non-Lua files of `src/`
-- (`build.install.lua`) beside the modules, `theme.assets_directory()` finds them through `package.path`, and a site
-- built from the installed rock holds the style sheet, the fonts and the scripts. Without them `hecate doc build`
-- wrote a site with no styles (found by the Phase 3 gate, OQ-34). Skipped where `luarocks` is not installed.
local test = require("hecate.test")
local util = require("lib.util")
local T = test.Case("DocRockTest")

local windows = util.is_windows()

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("a")
  f:close()
  return data
end

local function write(path, data)
  util.mkdir(path:match("^(.*)/[^/]*$"))
  local f = assert(io.open(path, "wb"))
  f:write(data)
  f:close()
end

local function absolute(path)
  local cwd = util.capture(windows and "cd" or "pwd"):gsub("[\r\n]+$", ""):gsub("\\", "/")
  return cwd .. "/" .. path
end

local function has_luarocks()
  local _, ok = util.capture(windows and "luarocks --version >NUL 2>&1" or "luarocks --version >/dev/null 2>&1")
  return ok
end

local SRC = "packages/doc/src/hecate/doc/theme/assets/"

local installed -- { tree, log } once for this file, false when there is no LuaRocks

--- `luarocks make` of the doc rockspec into a scratch tree under `.hecate/tmp` (not the system temporary directory).
local function make_tree()
  if installed ~= nil then return installed or nil end
  if not has_luarocks() then installed = false return nil end
  -- A fixed directory, emptied before each run (the test framework has no teardown of a file); `.hecate` is ignored by git.
  util.remove_tree(".hecate/tmp/doc-rock")
  util.mkdir(".hecate/tmp/doc-rock")
  local tree = absolute(".hecate/tmp/doc-rock")
  local cd = windows and "cd /d " or "cd "
  local log, ok = util.capture(("%s%s && luarocks make --tree %s --deps-mode none hecate-doc-scm-1.rockspec 2>&1")
    :format(cd, util.quote(absolute("packages/doc")), util.quote(tree)))
  assert(ok, log)
  installed = { tree = tree }
  return installed
end

function T:test_the_installed_rock_holds_every_asset_of_the_theme()
  local rock = make_tree()
  if not rock then return end
  local base = rock.tree .. "/share/lua/" .. _VERSION:match("%d+%.%d+") .. "/hecate/doc/theme/assets/"
  local count = 0
  for _, f in ipairs(util.walk("packages/doc/src/hecate/doc/theme/assets", "")) do
    local relative = f:gsub("\\", "/"):sub(#"packages/doc/src/hecate/doc/theme/assets/" + 1)
    self:assert_equal(read(f), read(base .. relative), relative .. " is installed, byte for byte")
    count = count + 1
  end
  self:assert_true(count > 20, "the walk found the assets")
  for _, relative in ipairs({ "theme.css", "theme.js", "mermaid/mermaid.min.js", "fonts/fira-sans-latin-400-normal.woff2",
    "mermaid/LICENSE", "brand/LICENSE" }) do
    self:assert_not_nil(read(base .. relative), relative)
  end
end

--- Runs a Lua script against the installed rock: the tree first on `package.path` (the sources of `doc` in the checkout
--- are not on it, so only the installed files can be found), the other packages and the native modules from the checkout.
local function run_script(tree, body)
  local checkout = absolute(".")
  local version = _VERSION:match("%d+%.%d+")
  local script = ([[
local tree, checkout = %q, %q
local paths = { tree .. "/share/lua/%s/?.lua", tree .. "/share/lua/%s/?/init.lua" }
for _, name in ipairs({ "core", "reactor", "json", "unicode", "unicode-data" }) do
  paths[#paths + 1] = checkout .. "/packages/" .. name .. "/src/?.lua"
  paths[#paths + 1] = checkout .. "/packages/" .. name .. "/src/?/init.lua"
end
package.path = table.concat(paths, ";")
package.cpath = checkout .. "/.hecate/rocks/lib/lua/%s/?.%s;" .. package.cpath
%s]]):format(tree, checkout, version, version, version, windows and "dll" or "so", body)
  local path = tree .. "/probe.lua"
  write(path, script)
  return util.capture(("%s %s 2>&1"):format(util.quote(util.interpreter()), util.quote(path)))
end

function T:test_assets_directory_finds_the_installed_style_sheet()
  local rock = make_tree()
  if not rock then return end
  local out, ok = run_script(rock.tree, [[
local file = package.searchpath("hecate.doc.theme", package.path)
local directory = require("hecate.doc.theme").assets_directory()
local css = io.open(directory .. "/theme.css", "rb")
print(file:gsub("\\", "/"))
print(directory:gsub("\\", "/"))
print(css ~= nil and #css:read("a") or "missing")
]])
  self:assert_true(ok, out)
  local file, directory, size = out:match("^([^\n]*)\n([^\n]*)\n([^\n]*)")
  self:assert_true(file:find(rock.tree, 1, true) == 1, "the module comes from the scratch tree: " .. tostring(file))
  self:assert_true(directory:find(rock.tree, 1, true) == 1, directory)
  self:assert_equal(#read(SRC .. "theme.css"), tonumber(size), "theme.css is in the directory")
end

local function native_built()
  return util.exists((".hecate/rocks/lib/lua/%s/hecate/doc/native.%s"):format(_VERSION:match("%d+%.%d+"), windows and "dll" or "so"))
end

function T:test_a_site_built_with_the_installed_rock_has_its_styles_fonts_and_scripts()
  local rock = make_tree()
  if not rock or not native_built() then return end
  local out, ok = run_script(rock.tree, [[
local doc = require("hecate.doc")
local fs = doc.MemoryFileSystem({ ["c/en/index.md"] = "---\ntitle: Home\n---\n# Home\n\n```mermaid\ngraph TD\n  A --> B\n```\n" })
doc.build({
  site_configuration = { title = "site", locales = { { code = "en", label = "English", lang = "en" } } },
  guides_dir = "c", output_dir = "o", file_system = fs,
})
for _, path in ipairs({ "assets/theme.css", "assets/theme.js", "assets/theme-init.js", "assets/mermaid-init.js",
  "assets/mermaid/mermaid.min.js", "assets/fonts/fira-sans-latin-400-normal.woff2" }) do
  local data = fs:read("o/" .. path)
  print(path, data and #data or "missing")
end
]])
  self:assert_true(ok, out)
  for _, path in ipairs({ "theme.css", "theme.js", "theme-init.js", "mermaid-init.js", "mermaid/mermaid.min.js",
    "fonts/fira-sans-latin-400-normal.woff2" }) do
    local size = out:match("assets/" .. path:gsub("%p", "%%%0") .. "\t(%w+)")
    self:assert_equal(#read(SRC .. path), tonumber(size), path .. " is in the site")
  end
end

return require("hecate.core").finalise(T)
