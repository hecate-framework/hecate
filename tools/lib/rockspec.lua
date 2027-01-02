-- Helpers of the `gen-rockspecs` task (pure functions).
local M = {}

--- The `build = { ... }` table of a rockspec text, or nil.
---@param text string
---@return string?
function M.build_block(text)
  return text:match("\nbuild = (%b{})")
end

--- Module name of a source file under `src/` (`src/hecate/core/init.lua` is `hecate.core`), or nil.
---@param path string  path relative to the package, `/` separated
---@return string?
function M.module_name(path)
  local rest = path:match("^src/(.+)%.lua$")
  if not rest then return nil end
  rest = rest:gsub("/init$", "")
  return (rest:gsub("/", "."))
end

--- The `modules` table of a builtin build: every Lua file of `src/`, sorted by module name.
---@param files string[]  paths relative to the package
---@return string
function M.modules_block(files)
  local entries = {}
  for _, file in ipairs(files) do
    local name = M.module_name(file)
    if name then entries[#entries + 1] = { name = name, file = file } end
  end
  if #entries == 0 then return "{}" end
  table.sort(entries, function(a, b) return a.name < b.name end)
  local lines = {}
  for _, e in ipairs(entries) do lines[#lines + 1] = ('    ["%s"] = "%s",'):format(e.name, e.file) end
  return "{\n" .. table.concat(lines, "\n") .. "\n  }"
end

--- Whether a path under `src/` is a file the rock installs next to the Lua modules without compiling it (a style sheet,
--- a font, a script for the browser, a licence text): any file of `src/` that is not Lua source and not hidden.
---@param path string  path relative to the package, `/` separated
---@return boolean
function M.is_data_file(path)
  if not path:match("^src/.+") or path:match("%.lua$") then return false end
  return path:match("([^/]+)$"):sub(1, 1) ~= "."
end

--- Key of a data file in `build.install.lua`. LuaRocks installs the file under the directory the dots of the key
--- name, with the file name of the source (extension kept), and ignores the last component of the key; the key of
--- `src/hecate/doc/theme/assets/theme.css` is `hecate.doc.theme.assets.theme`, and the dots of a file name become `_`
--- (`mermaid.min.js` is `mermaid_min_js`) so that the last component has none.
---@param path string  path relative to the package, `/` separated
---@return string?
function M.data_key(path)
  if not M.is_data_file(path) then return nil end
  local directory, leaf = path:match("^src/(.-)/?([^/]+)$")
  directory = directory:gsub("/", ".")
  leaf = leaf:gsub("%.", "_")
  return directory == "" and leaf or (directory .. "." .. leaf)
end

--- The `install.lua` table of a builtin build: every data file of `src/` (`is_data_file`), sorted by key, or nil.
---@param files string[]  paths relative to the package
---@return string?
function M.data_block(files)
  local entries = {}
  for _, file in ipairs(files) do
    local key = M.data_key(file)
    if key then entries[#entries + 1] = { key = key, file = file } end
  end
  if #entries == 0 then return nil end
  table.sort(entries, function(a, b) return a.key < b.key end)
  local lines = {}
  for _, e in ipairs(entries) do lines[#lines + 1] = ('      ["%s"] = "%s",'):format(e.key, e.file) end
  return "{\n" .. table.concat(lines, "\n") .. "\n    }"
end

--- Problems of the `install.lua` of a rockspec compared with the data files of `src/`.
---@param rock string
---@param text string
---@param files string[]
---@return string[]
function M.data_problems(rock, text, files)
  local problems = {}
  local build = M.build_block(text)
  local install = build and build:match("install%s*=%s*(%b{})")
  local block = install and install:match("lua%s*=%s*(%b{})") or "{}"
  local declared = {}
  for key, file in block:gmatch('%["([^"]+)"%]%s*=%s*"([^"]+)"') do declared[key] = file end
  local expected, owner = {}, {}
  for _, file in ipairs(files) do
    local key = M.data_key(file)
    if key then
      if owner[key] then
        problems[#problems + 1] = ("%s: %s and %s have the same install key %s"):format(rock, owner[key], file, key)
      end
      owner[key] = file
      expected[key] = file
    end
  end
  for key, file in pairs(expected) do
    if declared[key] == nil then
      problems[#problems + 1] = ("%s: %s is missing from build.install.lua (run gen-rockspecs)"):format(rock, file)
    elseif declared[key] ~= file then
      problems[#problems + 1] = ("%s: install key %s is %s, expected %s"):format(rock, key, declared[key], file)
    end
  end
  for key in pairs(declared) do
    if expected[key] == nil then
      problems[#problems + 1] = ("%s: build.install.lua lists %s, which has no file under src/"):format(rock, key)
    end
  end
  table.sort(problems)
  return problems
end

--- The build text with the `lua` table of its `install` table set to `block` (nil: removed).
---@param build string  a `{ ... }` build table
---@param block string?  a `{ ... }` table
---@return string
local function set_install_lua(build, block)
  local install = build:match("install%s*=%s*(%b{})")
  local function escape(s) return (s:gsub("%p", "%%%0")) end
  if install then
    local old = install:match("lua%s*=%s*(%b{})")
    local updated
    if old and block then
      local a, b = install:find("lua%s*=%s*" .. escape(old))
      updated = install:sub(1, a - 1) .. "lua = " .. block .. install:sub(b + 1)
    elseif old then
      local a, b = install:find("%s*lua%s*=%s*" .. escape(old) .. ",?")
      updated = install:sub(1, a - 1) .. install:sub(b + 1)
    elseif block then
      updated = install:gsub("^{", function() return "{\n    lua = " .. block .. "," end, 1)
    else
      return build
    end
    local a, b = build:find("install%s*=%s*" .. escape(install))
    return build:sub(1, a - 1) .. "install = " .. updated .. build:sub(b + 1)
  end
  if not block then return build end
  return (build:gsub("}$", function() return "  install = {\n    lua = " .. block .. ",\n  },\n}" end, 1))
end

--- Problems of the `modules` of a rockspec compared with the files of `src/`.
---@param rock string
---@param text string
---@param files string[]
---@return string[]
function M.module_problems(rock, text, files)
  local problems = {}
  local build = M.build_block(text)
  local block = build and build:match("modules%s*=%s*(%b{})") or "{}"
  local declared = {}
  for name, file in block:gmatch('%["([^"]+)"%]%s*=%s*"([^"]+)"') do declared[name] = file end
  local expected = {}
  for _, file in ipairs(files) do
    local name = M.module_name(file)
    if name then expected[name] = file end
  end
  for name, file in pairs(expected) do
    if declared[name] == nil then
      problems[#problems + 1] = ("%s: module %s (%s) is missing from build.modules"):format(rock, name, file)
    elseif declared[name] ~= file then
      problems[#problems + 1] = ("%s: module %s is %s, expected %s"):format(rock, name, declared[name], file)
    end
  end
  for name in pairs(declared) do
    if expected[name] == nil then
      problems[#problems + 1] = ("%s: build.modules lists %s, which has no file under src/"):format(rock, name)
    end
  end
  table.sort(problems)
  return problems
end

--- Puts the hand-made part of the `build` table of an existing rockspec into a generated one: a package that ships
--- native modules declares `build.install` (OQ-41), which a regeneration must not erase. `modules` is always the
--- generated one, since it follows `src/`.
---@param generated string
---@param existing string?  the rockspec on disk, if any
---@return string
function M.keep_build(generated, existing)
  local kept = existing and M.build_block(existing)
  if not kept then return generated end
  local default = M.build_block(generated)
  if not default or default == kept then return generated end
  local modules = default:match("modules%s*=%s*(%b{})")
  local old = kept:match("modules%s*=%s*(%b{})")
  local merged = kept
  if modules and old then
    local a, b = kept:find("modules%s*=%s*" .. old:gsub("%p", "%%%0"))
    merged = kept:sub(1, a - 1) .. "modules = " .. modules .. kept:sub(b + 1)
  end
  -- `install.lua` lists the data files of `src/`: generated too, while the rest of `install` is hand-made.
  local data = default:match("install%s*=%s*(%b{})")
  merged = set_install_lua(merged, data and data:match("lua%s*=%s*(%b{})"))
  if merged == default then return generated end
  local first, last = generated:find("\nbuild = " .. default:gsub("%p", "%%%0"))
  if not first then return generated end
  return generated:sub(1, first - 1) .. "\nbuild = " .. merged .. generated:sub(last + 1)
end

--- Packages released outside the lockstep version of ADR 0005, with the licence they declare. The rock version of
--- `unicode-data` is the Unicode version followed by a revision (`18.0.0-1`, ADR 0032); it is released on the
--- Unicode schedule and never bumped with `VERSION`.
M.exempt = { ["unicode-data"] = { license = "Unicode-3.0", versioned_by = "Unicode" } }

--- Packages whose top-level module has no `version` field of the package: the data rock is released outside the
--- lockstep and its module exposes `unicode_version`, the Unicode version, which is also its rock version (ADR 0032).
--- `hecate.unicode` is not exempt: its `version` is the lockstep `VERSION` and it reports the Unicode version as
--- `unicode_version` (owner decision of 2026-11-25, OQ-150).
M.version_field_exempt = { ["unicode-data"] = true }

--- The `version` field of a top-level module, read from its text: a `version = "..."` entry of the table constructor
--- (indented by two spaces) or a `<name>.version = "..."` assignment at the start of a line.
---@param text string
---@return string?
function M.module_version(text)
  local v = ("\n" .. text):match('\n  version = "([^"\n]*)"') or ("\n" .. text):match('\n[%a_][%w_]*%.version = "([^"\n]*)"')
  return v
end

--- The text with the `version` field of a top-level module set to `version` (the field `module_version` reads).
---@param text string
---@param version string
---@return string? text  nil when the text has no such field
function M.set_module_version(text, version)
  local escaped = version:gsub("%%", "%%%%")
  local out, n = ("\n" .. text):gsub('(\n  version = ")[^"\n]*(")', "%1" .. escaped .. "%2", 1)
  if n == 0 then
    out, n = ("\n" .. text):gsub('(\n[%a_][%w_]*%.version = ")[^"\n]*(")', "%1" .. escaped .. "%2", 1)
  end
  if n == 0 then return nil end
  return out:sub(2)
end

--- The licence identifier a package rockspec declares (MIT unless the package is listed in `M.exempt`).
---@param name string
---@return string
function M.license(name) return M.exempt[name] and M.exempt[name].license or "MIT" end

--- Dependencies on rocks that are not ours, by package. The README "Depends on" cell only names `hecate-*` rocks, so
--- `gen-rockspecs` takes these from here and `check-rockspecs` fails when a rockspec lacks one. `luv` is a runtime
--- dependency of the reactor (ADR 0002, OQ-153); without it a published `hecate-reactor` installs and fails at
--- `require "luv"`.
---@type table<string, string[]>
M.external = { reactor = { "luv >= 1.53.0, < 1.54" }, security = { "luasodium >= 2.4.1, < 2.5" } }

--- The external dependency strings of a package (`M.external`).
---@param name string
---@return string[]
function M.external_dependencies(name) return M.external[name] or {} end

--- The external dependencies of a package that a rockspec text does not declare.
---@param name string
---@param text string
---@return string[]
function M.missing_external(name, text)
  local block = text:match("\ndependencies%s*=%s*(%b{})") or ""
  local missing = {}
  for _, dependency in ipairs(M.external_dependencies(name)) do
    if not block:find('"' .. dependency .. '"', 1, true) then missing[#missing + 1] = dependency end
  end
  return missing
end

--- The dependencies of a package from the "Depends on" cell of its README: `{ name, minimum? }`. A dependency
--- written `[`unicode-data`](../unicode-data) (>= 18.0.0)` carries a minimum version.
---@param cell string
---@return { name: string, minimum: string? }[]
function M.readme_dependencies(cell)
  local out = {}
  for name, rest in cell:gmatch("%[`([%w_%-]+)`%]%b()([^%[]*)") do
    out[#out + 1] = { name = name, minimum = rest:match("%(>=%s*([%d%.]+)%)") }
  end
  return out
end

--- The rockspec dependency string of a hecate package: `"hecate-x"` or `"hecate-x >= 1.2.3"`.
---@param dependency { name: string, minimum: string? }
---@return string
function M.dependency_string(dependency)
  return ('"hecate-%s%s"'):format(dependency.name, dependency.minimum and (" >= " .. dependency.minimum) or "")
end

--- Problems of the constraints on `hecate-*` dependencies of a rockspec text: inside the lockstep a dependency
--- has none; the only constraint allowed is a lower bound `>= x.y.z` (no exact pin, no upper bound; ADR 0032).
---@param rock string
---@param text string
---@return string[]
function M.constraint_problems(rock, text)
  local problems = {}
  local block = text:match("\ndependencies%s*=%s*(%b{})") or ""
  for name, constraint in block:gmatch('"(hecate[%w%-]*)%s*([^"]*)"') do
    if constraint ~= "" and not constraint:match("^>=%s*%d+%.%d+%.%d+$") then
      problems[#problems + 1] = ("%s: dependency %s has constraint '%s': only a lower bound '>= x.y.z' is allowed"):format(rock, name, constraint)
    end
  end
  return problems
end

--- The longest `description.summary` that luarocks.org takes: its column is `character varying(255)`, and an upload with a
--- longer summary fails with a bare "API failure: /upload" (found by the upload of `hecate-reactor`, 0.1.0rc2).
M.SUMMARY_LIMIT = 255

--- The problem of the `description.summary` of a rockspec text when it is longer than `SUMMARY_LIMIT` characters.
---@param rock string
---@param text string
---@return string[]
function M.summary_problems(rock, text)
  local summary = text:match('\n%s*summary%s*=%s*"([^\n]*)",%s*\n')
  if not summary then return {} end
  local length = utf8.len(summary) or #summary
  if length <= M.SUMMARY_LIMIT then return {} end
  return { ("%s: description.summary has %d characters, luarocks.org takes %d at most (the upload fails otherwise)"):format(rock, length, M.SUMMARY_LIMIT) }
end

--- Problem with the version of a released rockspec, or nil: `scm-1` is the development version; a package in the
--- lockstep is at `VERSION-<revision>`, an exempt package at `<unicode version>-<revision>`.
---@param name string  package name
---@param version string  rockspec version
---@param lockstep string  content of VERSION
---@param unicode_version string?  the Unicode version of `unicode-data`
---@return string?
function M.version_problem(name, version, lockstep, unicode_version)
  if version == "scm-1" then return nil end
  local expected = M.exempt[name] and unicode_version or lockstep
  if not expected then return ("%s: no version to compare with"):format(name) end
  if not version:match("^" .. expected:gsub("%p", "%%%0") .. "%-%d+$") then
    return ("%s: version %s is not %s-<revision> (%s)"):format(name, version, expected,
      M.exempt[name] and "the Unicode version, ADR 0032" or "VERSION, ADR 0005")
  end
  return nil
end

--- The rockspec of a release from the `scm-1` rockspec of a package: `version` becomes the version of the rock and the
--- `source` table names the `tag` of the mirror to fetch (a rockspec of a release builds the sources of its tag, not the head
--- of the default branch). Nil when the text is not an `scm-1` rockspec or its source has no `url`.
---@param text string
---@param version string   `0.1.0-0`, or `18.0.0-0` for `unicode-data` (ADR 0032)
---@param tag string   the tag of the mirror
---@param prefix? string   put in front of every path of `build.modules` (`packages/hecate/`: the source is the monorepo, whose root is not the package, OQ-157)
---@return string?
function M.release_text(text, version, tag, prefix)
  if not text:find('\nversion%s*=%s*"scm%-1"') then return nil end
  local source = text:match("\nsource%s*=%s*(%b{})")
  if not source or not source:find("url%s*=%s*\"[^\"]+\"") then return nil end
  local patched = source:gsub('(url%s*=%s*"[^"]+",?)', function(url)
    if not url:find(",$") then url = url .. "," end
    return url .. '\n  tag = "' .. tag .. '",'
  end, 1)
  local start, stop = text:find(source, 1, true)
  local out = text:sub(1, start - 1) .. patched .. text:sub(stop + 1)
  local build = prefix and M.build_block(out)
  if build then
    local moved = build:gsub('(%]%s*=%s*")([^"]+)(")', function(open, path, close)
      if path:sub(1, #prefix) == prefix then return nil end
      return open .. prefix .. path .. close
    end)
    local b, e = out:find(build, 1, true)
    out = out:sub(1, b - 1) .. moved .. out:sub(e + 1)
  end
  return (out:gsub('\nversion%s*=%s*"scm%-1"', '\nversion = "' .. version .. '"', 1))
end

--- The rockspec of a binary rock (ADR 0021, OQ-41): the source rockspec plus `build.install.lib` for the native
--- modules built on this platform, and `copy_directories` for the directory holding the licence page of the Rust
--- crates (`native/LICENSES-rust.md`). Nil when the rockspec has no `build` table or already installs native modules or directories by hand
--- (`install.lua`, the data files of `src/`, stays).
---@param text string
---@param libs table<string, string>  module name -> built file, relative to the rock's source directory
---@param licences string  directory (relative to the source directory) that holds the licence page
---@return string?
function M.binary_text(text, libs, licences)
  local build = M.build_block(text)
  if not build or build:find("copy_directories%s*=") then return nil end
  local install = build:match("install%s*=%s*(%b{})")
  if build:find("install%s*=") and (not install or install:find("lib%s*=")) then return nil end
  local names = {}
  for name in pairs(libs) do names[#names + 1] = name end
  table.sort(names)
  local entries = {}
  for _, name in ipairs(names) do entries[#entries + 1] = ('["%s"] = "%s"'):format(name, libs[name]) end
  local lib = ("lib = { %s }"):format(table.concat(entries, ", "))
  local extra = ('  copy_directories = { "%s" },\n'):format(licences)
  local patched
  if install then
    -- The data files of the package (`install.lua`) stay; the built modules join them in the same table.
    local merged = install:gsub("^{", function() return "{\n    " .. lib .. "," end, 1)
    local a, b = build:find("install%s*=%s*" .. install:gsub("%p", "%%%0"))
    patched = build:sub(1, a - 1) .. "install = " .. merged .. build:sub(b + 1)
    patched = patched:gsub("}$", function() return extra .. "}" end)
  else
    patched = build:gsub("}$", function() return "  install = { " .. lib .. " },\n" .. extra .. "}" end)
  end
  local start, stop = text:find(build, 1, true)
  return text:sub(1, start - 1) .. patched .. text:sub(stop + 1)
end

--- Problems of the licence page of a package that compiles Rust crates into its binary: the page must exist
--- (owner request of 2026-11-18). A package without a Rust module has none to check.
---@param name string
---@param has_rust boolean  the package has `native/Cargo.toml`
---@param has_page boolean  `native/LICENSES-rust.md` exists
---@return string[]
function M.licence_page_problems(name, has_rust, has_page)
  if has_rust and not has_page then
    return { ("hecate-%s: native/LICENSES-rust.md is missing: run gen-rust-licences (the binary rock ships it)"):format(name) }
  end
  return {}
end

return M
