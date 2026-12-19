-- release verify [--skip-gates]: what must hold before a release is tagged (`release.yml` rehearses the build, this
-- checks the repository). It runs the static gates that decide whether the tree is releasable, then checks the
-- changelog: the section of the version in `VERSION` exists and states its Lua line, and `[Unreleased]` is empty.
-- `Proposed` ADRs are listed (`data.proposed`), they do not fail the task: promoting an ADR is an owner gate.
-- release prepare <X.Y.Z[pre]>: writes `VERSION`, the `version` field of each top-level module, and turns `[Unreleased]`
-- into the section of the release.
-- release sbom [--out=<file>]: the SPDX 2.3 JSON document of the packages of the tree at the version of `VERSION`
-- (default `.hecate/release/sbom.spdx.json`); signing it is a step of release.yml.
-- release rocks [--plan]: the rocks of the tree in publication order (each after its Hecate dependencies, name and
-- version of the release revision 1). Publishing is an owner gate: only the plan exists, with or without `--plan`.
-- release sign <dir> [--out=<file>]: step 1, the checksums: a `SHA256SUMS` file (`sha256sum` format, sorted by name)
-- of the regular files of <dir> (default output `<dir>/SHA256SUMS`, itself left out).
-- release sign-packages <dir> --apk-key=... --apk-key-name=... --gpg-key-id=...: step 2, the signatures of the Linux packages.
-- release notes [--out=<file>]: the release notes of the version of `VERSION`, grouped by kind and scope.
-- release packages <dir> [--out=<dir>]: step 1, the Homebrew formula and winget manifests from `<dir>/SHA256SUMS`.
-- `binaries` is specified in automation.md and still to do.

local M = {}

M.GATES = {
  "check-versions", "check-rockspecs", "check-package-structure", "check-adr-index", "check-boundaries",
}

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

--- The problems of a changelog for the release of `version` (`X.Y.Z[pre]`, without revision).
---@param text string
---@param version string
---@return string[] problems
function M.changelog_problems(text, version)
  local problems = {}
  local sections, current = {}, nil
  for line in (text .. "\n"):gmatch("([^\r\n]*)\r?\n") do
    local heading = line:match("^## %[([^%]]+)%]")
    if heading then
      current = { name = heading, title = line, body = {} }
      sections[#sections + 1] = current
    elseif current and line:match("%S") and not line:match("^###") then
      current.body[#current.body + 1] = line
    end
  end
  local unreleased, wanted
  for _, s in ipairs(sections) do
    if s.name == "Unreleased" then unreleased = s end
    if s.name == version then wanted = s end
  end
  if not wanted then
    problems[#problems + 1] = ("CHANGELOG.md has no section [%s]"):format(version)
  else
    if not wanted.title:find("Lua%s+%d+%.%d+") then
      problems[#problems + 1] = ("the section [%s] of CHANGELOG.md does not state the Lua line (`— Lua 5.5`)"):format(version)
    end
    if #wanted.body == 0 then
      problems[#problems + 1] = ("the section [%s] of CHANGELOG.md has no entry"):format(version)
    end
  end
  if unreleased and #unreleased.body > 0 then
    problems[#problems + 1] = "the [Unreleased] section of CHANGELOG.md still has entries: move them to the release section"
  end
  return problems
end

--- The problems of the compatibility page (`website/user/en/reference/compatibility.md`) for `version`: a table row
--- for its major line (`0.x` for `0.4.2rc1`) that names the Lua line the changelog section states.
---@param text string
---@param version string
---@param lua_line string  e.g. `5.5`
---@return string[] problems
function M.compatibility_problems(text, version, lua_line)
  local major = version:match("^(%d+)%.")
  for line in text:gmatch("[^\r\n]+") do
    local first, rest = line:match("^|%s*([^|]-)%s*|(.*)$")
    if first and major and first:match("^" .. major .. "%.[%dx]") then
      if rest:find(lua_line, 1, true) then return {} end
      return { ("the compatibility page row of %s does not name Lua %s"):format(first, lua_line) }
    end
  end
  return { ("the compatibility page has no row for the %s.x line"):format(tostring(major)) }
end

--- The `Proposed` ADRs of an index (`docs/adr/README.md`).
---@param text string
---@return string[] rows  e.g. `0011 ORM follows Data Mapper + Unit of Work`
function M.proposed(text)
  local rows = {}
  for line in text:gmatch("[^\r\n]+") do
    local number, title, status = line:match("^| %[(%d+)%]%b() | (.-) | (%w+) |%s*$")
    if status == "Proposed" then rows[#rows + 1] = number .. " " .. title end
  end
  return rows
end

--- Whether a changelog heading names a pre-release version (`0.1.0rc2`: `X.Y.Z` then `alpha`, `beta`, `rc` or `pre` and a number).
---@param name string
---@return boolean
local function is_prerelease_heading(name)
  local rest = name:match("^%d+%.%d+%.%d+(.+)$")
  local word = rest and rest:match("^(%a+)%d+$")
  return word == "alpha" or word == "beta" or word == "rc" or word == "pre"
end

--- Merges changelog section bodies into one, by kind (`### Added`, ...): the kinds in order of first appearance, and under
--- each kind the entries of the bodies in the order given.
---@param bodies string[]
---@return string body  starts and ends with a line feed, as the body of a section
local function merge_bodies(bodies)
  local order, kinds = {}, {}
  for _, body in ipairs(bodies) do
    local kind = ""
    for line in (body .. "\n"):gmatch("([^\n]*)\n") do
      local heading = line:match("^### (.+)$")
      if heading then
        kind = heading
      elseif line:match("%S") then
        if not kinds[kind] then
          kinds[kind] = {}
          order[#order + 1] = kind
        end
        table.insert(kinds[kind], line)
      end
    end
  end
  local blocks = {}
  for _, kind in ipairs(order) do
    local lines = table.concat(kinds[kind], "\n")
    blocks[#blocks + 1] = kind == "" and lines or ("### %s\n\n%s"):format(kind, lines)
  end
  return "\n" .. table.concat(blocks, "\n\n") .. "\n"
end

--- For the release of a version without a pre-release part, moves into `[Unreleased]` the entries of every pre-release
--- section (`[0.1.0rc2]`, `[0.1.0rc1]`) between it and the last section of a stable version, merged by kind, and removes those
--- sections: the section of the stable version then describes everything since the previous stable version. A changelog
--- without such a section is returned unchanged.
---@param text string
---@return string text
function M.fold_prereleases(text)
  -- A line feed in front, so that a heading on the first line is found like the others; removed at the end.
  text = "\n" .. text
  local starts, names, init = {}, {}, 1
  while true do
    local found, _, name = text:find("\n## %[([^%]\n]+)%]", init)
    if not found then break end
    starts[#starts + 1], names[#names + 1] = found + 1, name
    init = found + 1
  end
  local unreleased
  for i, name in ipairs(names) do
    if name == "Unreleased" then unreleased = i break end
  end
  if not unreleased then return text:sub(2) end
  local folded = {}
  for i = unreleased + 1, #names do
    if not is_prerelease_heading(names[i]) then break end
    folded[#folded + 1] = i
  end
  if #folded == 0 then return text:sub(2) end
  local function section(i) return text:sub(starts[i], (starts[i + 1] or #text + 2) - 1) end
  local bodies = {}
  for _, i in ipairs({ unreleased, table.unpack(folded) }) do
    bodies[#bodies + 1] = (section(i):gsub("^[^\n]*\n?", "", 1)):gsub("\n+$", "")
  end
  local drop = {}
  for _, i in ipairs(folded) do drop[i] = true end
  local out = { text:sub(1, starts[1] - 1) }
  for i = 1, #names do
    if i == unreleased then
      local heading = section(i):match("^[^\n]*")
      out[#out + 1] = heading .. "\n" .. merge_bodies(bodies) .. "\n"
    elseif not drop[i] then
      out[#out + 1] = section(i)
    end
  end
  return (table.concat(out):sub(2):gsub("\n+$", "\n"))
end

--- Turns the `[Unreleased]` section of a changelog into the section of `version`, dated `date`. For a version without a
--- pre-release part, the pre-release sections since the last stable version are folded into it first (`fold_prereleases`).
---@param text string
---@param version string
---@param date string  `YYYY-MM-DD`
---@return string? text
---@return string? problem
function M.promote_unreleased(text, version, date)
  if version:match("^%d+%.%d+%.%d+$") then text = M.fold_prereleases(text) end
  if text:find("\n## %[" .. version:gsub("%p", "%%%0") .. "%]") then
    return nil, ("CHANGELOG.md already has a section [%s]"):format(version)
  end
  local head, lua_line, rest = text:match("^(.-\n?)## %[Unreleased%]([^\n]*)\n(.*)$")
  if not head then return nil, "CHANGELOG.md has no [Unreleased] section" end
  local body, tail = rest:match("^(.-)(\n## %[.*)$")
  if not body then body, tail = rest, "" end
  if not body:match("%S") then return nil, "the [Unreleased] section of CHANGELOG.md has no entry to release" end
  local lua = lua_line:match("Lua%s+%d+%.%d+") or "Lua 5.5"
  return ("%s## [Unreleased] — %s\n\n## [%s] — %s — %s\n%s%s"):format(head, lua, version, date, lua, body:gsub("%%", "%%%%"), tail), nil
end

--- For a revision of a released version (`0.1.0-1`): moves the entries of `[Unreleased]` into the section of `version`, merged by
--- kind (`### Added`, ...), and leaves `[Unreleased]` empty. The section keeps its heading and date: it describes the version,
--- and a revision is a new build of it.
---@param text string
---@param version string
---@return string? text
---@return string? problem
function M.add_unreleased_to_release(text, version)
  local head, lua_line, rest = text:match("^(.-\n?)## %[Unreleased%]([^\n]*)\n(.*)$")
  if not head then return nil, "CHANGELOG.md has no [Unreleased] section" end
  local body, tail = rest:match("^(.-)(\n## %[.*)$")
  if not body or not body:match("%S") then
    return nil, "the [Unreleased] section of CHANGELOG.md has no entry to add to the release"
  end
  local at = tail:find("\n## %[" .. version:gsub("%p", "%%%0") .. "%]")
  if not at then return nil, ("CHANGELOG.md has no section [%s]"):format(version) end
  local heading_end = tail:find("\n", at + 1) or #tail + 1
  local heading = tail:sub(at + 1, heading_end - 1)
  local after = tail:sub(heading_end + 1)
  local section, remainder = after:match("^(.-)(\n## %[.*)$")
  if not section then section, remainder = after, "" end
  local merged = merge_bodies({ section, body })
  return head .. "## [Unreleased]" .. lua_line .. "\n" .. tail:sub(1, at - 1) .. "\n" .. heading .. "\n" .. merged .. remainder, nil
end

M.description = "release verify: the static gates, the changelog section of VERSION and the Proposed ADRs (no publishing)"

---@param ctx { root: string, args: string[], today?: string }
---@return table
function M.prepare(ctx)
  local version = ctx.args[2]
  local revision = ctx.args[3] or "0"
  if not require("lib.release_version").is_base(version) or not revision:match("^%d+$") then
    return { ok = false, problems = { "usage: release prepare <X.Y.Z[pre]> [<revision>] (no `v`; the revision is a number, default 0)" } }
  end
  local current = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  local revised = current == version
  if revised and tonumber(revision) == 0 then
    return { ok = false, problems = { ("VERSION already is %s: to release a revision of it, pass the revision (`release prepare %s 1`)"):format(version, version) } }
  end
  if not revised and tonumber(revision) > 0 then
    return { ok = false, problems = { ("revision %s of %s: that version is not released (VERSION is %s); its first release has revision 0"):format(revision, version, tostring(current)) } }
  end
  local changelog = read(ctx.root .. "/CHANGELOG.md")
  if not changelog then return { ok = false, problems = { "CHANGELOG.md is missing" } } end
  local updated, problem
  if revised then
    updated, problem = M.add_unreleased_to_release(changelog, version)
  else
    updated, problem = M.promote_unreleased(changelog, version, ctx.today or tostring(os.date("!%Y-%m-%d")))
  end
  if not updated then return { ok = false, problems = { problem } } end
  -- The `version` field of each top-level module follows VERSION (`check-versions`).
  local files = { { "/CHANGELOG.md", updated } }
  if not revised then files[#files + 1] = { "/VERSION", version .. "\n" } end
  local package_kind = require("lib.package_kind")
  local rockspec = require("lib.rockspec")
  for _, name in ipairs(revised and {} or package_kind.rocks(ctx.root)) do
    if not rockspec.version_field_exempt[name] then
      local rel = name == "hecate" and "/packages/hecate/src/hecate/init.lua"
        or ("/packages/%s/src/hecate/%s/init.lua"):format(name, (name:gsub("-", "_")))
      local text = read(ctx.root .. rel)
      local changed = text and rockspec.set_module_version(text, version)
      if changed then files[#files + 1] = { rel, changed } end
    end
  end
  for _, file in ipairs(files) do
    local f = assert(io.open(ctx.root .. file[1], "wb"))
    f:write(file[2])
    f:close()
  end
  return { ok = true, problems = {}, data = { version = version, previous = current } }
end

---@param ctx { root: string, args: string[], today?: string }
---@return table
function M.sbom(ctx)
  local util = require("lib.util")
  local sbom = require("lib.sbom")
  local version = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  if not version then return { ok = false, problems = { "VERSION is missing or empty" } } end
  local out = ".hecate/release/sbom.spdx.json"
  for _, a in ipairs(ctx.args) do out = a:match("^%-%-out=(.+)$") or out end
  local packages = {}
  for _, dir in ipairs(util.list_dir(ctx.root .. "/packages")) do
    for _, file in ipairs(util.list_dir(ctx.root .. "/packages/" .. dir)) do
      if file:match("%.rockspec$") then
        local parsed = sbom.parse_rockspec(read(ctx.root .. "/packages/" .. dir .. "/" .. file) or "")
        if parsed then packages[#packages + 1] = parsed end
      end
    end
  end
  if #packages == 0 then return { ok = false, problems = { "no rockspec under packages/" } } end
  local externals = 0
  for _, p in ipairs(packages) do
    p.external = {}
    local dir = ctx.root .. "/packages/" .. p.name:gsub("^hecate%-", "")
    for _, c in ipairs(sbom.parse_cargo_lock(read(dir .. "/native/Cargo.lock") or "")) do
      p.external[#p.external + 1] = { kind = "crate", name = c.name, version = c.version, checksum = c.checksum }
    end
    local vendored = sbom.parse_vendored(read(dir .. "/csrc/vendor/VENDORED.md") or "")
    if vendored then
      p.external[#p.external + 1] = {
        kind = "c", name = vendored.name, version = vendored.version, license = vendored.license, upstream = vendored.upstream,
      }
    end
    externals = externals + #p.external
  end
  local text = sbom.encode({ version = version, date = ctx.today or tostring(os.date("!%Y-%m-%d")), packages = packages })
  local path = ctx.root .. "/" .. out
  util.mkdir(path:match("^(.*)/[^/]*$"))
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
  return { ok = true, problems = {}, data = { version = version, packages = #packages, externals = externals, file = out } }
end

--- The rocks of the tree in publication order.
---@param ctx { root: string, args: string[] }
---@return table
function M.rocks(ctx)
  local util = require("lib.util")
  local sbom = require("lib.sbom")
  local plan = require("lib.rock_plan")
  local version = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  if not version then return { ok = false, problems = { "VERSION is missing or empty" } } end
  local packages = {}
  for _, dir in ipairs(util.list_dir(ctx.root .. "/packages")) do
    for _, file in ipairs(util.list_dir(ctx.root .. "/packages/" .. dir)) do
      if file:match("%.rockspec$") then
        local parsed = sbom.parse_rockspec(read(ctx.root .. "/packages/" .. dir .. "/" .. file) or "")
        if parsed then packages[#packages + 1] = parsed end
      end
    end
  end
  if #packages == 0 then return { ok = false, problems = { "no rockspec under packages/" } } end
  local order, problem = plan.order(packages)
  if not order then return { ok = false, problems = { problem } } end
  local rocks = {}
  for i, name in ipairs(order) do rocks[i] = name .. " " .. version .. "-1" end
  return { ok = true, problems = {}, data = { version = version, order = order, rocks = rocks } }
end

--- Writes the SHA256SUMS file of a directory of release artefacts.
---@param ctx { root: string, args: string[] }
---@return table
function M.sign(ctx)
  local util = require("lib.util")
  local sha256 = require("lib.sha256")
  local dir, out
  for i = 2, #ctx.args do
    local o = ctx.args[i]:match("^%-%-out=(.+)$")
    if o then out = o else dir = ctx.args[i] end
  end
  if not dir then return { ok = false, problems = { "usage: release sign <dir> [--out=<file>]" } } end
  local abs = dir:match("^/") and dir or (ctx.root .. "/" .. dir)
  if not util.is_dir(abs) then return { ok = false, problems = { "not a directory: " .. dir } } end
  local target = out and (out:match("^/") and out or (ctx.root .. "/" .. out)) or (abs .. "/SHA256SUMS")
  local lines, count = {}, 0
  for _, name in ipairs(util.list_dir(abs)) do
    local path = abs .. "/" .. name
    if path ~= target and not util.is_dir(path) then
      local data = read(path)
      if not data then return { ok = false, problems = { "cannot read " .. path } } end
      lines[#lines + 1] = sha256.hex(data) .. "  " .. name
      count = count + 1
    end
  end
  if count == 0 then return { ok = false, problems = { "no file to checksum in " .. dir } } end
  local f = assert(io.open(target, "wb"))
  f:write(table.concat(lines, "\n"), "\n")
  f:close()
  return { ok = true, problems = {}, data = { files = count, file = target } }
end

--- `release packages <dir> [--out=<dir>]`: the Homebrew formula and the winget manifests of the release whose archives
--- are listed in `<dir>/SHA256SUMS` (written by `release sign`), under `<out>` (default `.hecate/release/packages`).
---@param ctx { root: string, args: string[] }
---@return table
function M.packages(ctx)
  local util = require("lib.util")
  local manifests = require("lib.package_manifests")
  local dir, out, release_tag
  for i = 2, #ctx.args do
    local o = ctx.args[i]:match("^%-%-out=(.+)$")
    local t = ctx.args[i]:match("^%-%-tag=(.+)$")
    if o then out = o elseif t then release_tag = t else dir = ctx.args[i] end
  end
  if not dir then return { ok = false, problems = { "usage: release packages <dir> [--out=<dir>] [--tag=<X.Y.Z[pre]-R>]" } } end
  local function abs(p) return p:match("^/") and p or (ctx.root .. "/" .. p) end
  local sums_text = read(abs(dir) .. "/SHA256SUMS")
  if not sums_text then return { ok = false, problems = { "no SHA256SUMS in " .. dir .. " (run `release sign` first)" } } end
  local sums = {}
  for hex, name in sums_text:gmatch("(%x+)  ([^\n]+)") do sums[name] = hex end
  local version = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  if not version then return { ok = false, problems = { "VERSION is missing or empty" } } end
  local tag = release_tag or (version .. "-1")
  local formula, problems = manifests.homebrew_formula(tag, sums)
  local winget, wproblems = manifests.winget_manifests(tag, sums)
  for _, p in ipairs(wproblems) do problems[#problems + 1] = p end
  if not formula or not winget then return { ok = false, problems = problems } end
  local target = abs(out or ".hecate/release/packages")
  util.mkdir(target .. "/winget")
  local function put(path, text)
    local f = assert(io.open(path, "wb"))
    f:write(text)
    f:close()
  end
  put(target .. "/hecate.rb", formula)
  for name, text in pairs(winget) do put(target .. "/winget/" .. name, text) end
  return { ok = true, problems = {}, data = { dir = target, version = tag } }
end

--- `release sign-packages <dir> --apk-key=<pem> --apk-key-name=<name> --gpg-key-id=<id> [--gpg-passphrase-file=<file>]
--- [--gpg-home=<dir>]`: step 2 of `sign`, the signatures of the Linux packages of the release (OQ-154). The Alpine `.apk` gets
--- an RSA-SHA256 signature stream (`lib/linux_package.lua`, verified by `apk` with the public key installed under
--- `<name>`), the `.rpm` a GPG signature (`rpmsign --addsign`), the Arch `.pkg.tar.zst` a detached `.sig`; the `.deb` stays
--- unsigned until there is a signed apt repository. The `.sha256` of a package that changed is written again.
---@param ctx { root: string, args: string[], run?: fun(cmd: string): string, boolean }
---@return table
function M.sign_packages(ctx)
  local util = require("lib.util")
  local sha256 = require("lib.sha256")
  local linux_package = require("lib.linux_package")
  local opts, dir = {}, nil
  for i = 2, #ctx.args do
    local key, value = ctx.args[i]:match("^%-%-([%w-]+)=(.*)$")
    if key then opts[key] = value else dir = ctx.args[i] end
  end
  local usage = "usage: release sign-packages <dir> --apk-key=<pem> --apk-key-name=<name> --gpg-key-id=<id> [--gpg-passphrase-file=<file>] [--gpg-home=<dir>]"
  if not (dir and opts["apk-key"] and opts["apk-key-name"] and opts["gpg-key-id"]) then return { ok = false, problems = { usage } } end
  local function abs(p) return p:match("^/") and p or (ctx.root .. "/" .. p) end
  local directory = abs(dir)
  if not util.is_dir(directory) then return { ok = false, problems = { "not a directory: " .. dir } } end
  local run = ctx.run or util.capture
  local scratch = ctx.root .. "/.hecate/tmp"
  util.mkdir(scratch)
  local function write(path, data)
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(data)
    f:close()
    return true
  end
  local function checksum(path, name)
    local data = read(path)
    return data and write(path .. ".sha256", ("%s  %s\n"):format(sha256.hex(data), name))
  end
  local gpg = "--batch --yes --pinentry-mode loopback"
  if opts["gpg-home"] then gpg = "--homedir " .. util.quote(abs(opts["gpg-home"])) .. " " .. gpg end
  if opts["gpg-passphrase-file"] then gpg = gpg .. " --passphrase-file " .. util.quote(abs(opts["gpg-passphrase-file"])) end
  local problems, signed = {}, { apk = 0, rpm = 0, archlinux = 0 }
  for _, name in ipairs(util.list_dir(directory)) do
    local path = directory .. "/" .. name
    if name:match("%.apk$") then
      local bytes = read(path)
      local out, err = linux_package.apk_sign(bytes or "", abs(opts["apk-key"]), opts["apk-key-name"], { scratch = scratch })
      if out and write(path, out) and checksum(path, name) then signed.apk = signed.apk + 1
      else problems[#problems + 1] = "cannot sign " .. name .. ": " .. tostring(err) end
    elseif name:match("%.rpm$") then
      -- `rpmsign` calls gpg itself, with the default `__gpg_sign_cmd`: the key, the home of the keyring and the loopback
      -- pinentry (so that no terminal is needed) are given through the documented macros.
      local extra = "--pinentry-mode loopback"
      if opts["gpg-passphrase-file"] then extra = extra .. " --passphrase-file " .. abs(opts["gpg-passphrase-file"]) end
      local defines = { "_gpg_name " .. opts["gpg-key-id"], "_gpg_sign_cmd_extra_args " .. extra }
      if opts["gpg-home"] then defines[#defines + 1] = "_gpg_path " .. abs(opts["gpg-home"]) end
      local parts = { "rpmsign" }
      for _, define in ipairs(defines) do parts[#parts + 1] = "--define " .. util.quote(define) end
      parts[#parts + 1] = "--addsign " .. util.quote(path) .. " 2>&1"
      local command = table.concat(parts, " ")
      local out, ok = run(command)
      if ok and checksum(path, name) then signed.rpm = signed.rpm + 1
      else problems[#problems + 1] = "rpmsign failed for " .. name .. ": " .. tostring(out) end
    elseif name:match("%.pkg%.tar%.zst$") then
      local command = ("gpg %s --local-user %s --detach-sign --output %s %s 2>&1"):format(gpg, util.quote(opts["gpg-key-id"]), util.quote(path .. ".sig"), util.quote(path))
      local out, ok = run(command)
      if ok and util.exists(path .. ".sig") then signed.archlinux = signed.archlinux + 1
      else problems[#problems + 1] = "gpg failed for " .. name .. ": " .. tostring(out) end
    end
  end
  if #problems > 0 then return { ok = false, problems = problems } end
  if signed.apk + signed.rpm + signed.archlinux == 0 then return { ok = false, problems = { "no package to sign in " .. dir } } end
  return { ok = true, problems = {}, data = signed }
end

--- The grouped release notes of `version`, from its changelog section: for each kind (`### Added`, ...), the entries
--- grouped by scope (`` `router`: `` or `feat(router):`, the prefix removed), scopes sorted, entries in file order.
---@param text string
---@param version string
---@return string? notes
---@return string? problem
function M.release_notes(text, version)
  local body = text:match("\n## %[" .. version:gsub("%p", "%%%0") .. "%][^\n]*\n(.-)\n## %[") or text:match("\n## %[" .. version:gsub("%p", "%%%0") .. "%][^\n]*\n(.*)$")
  if not body then return nil, ("CHANGELOG.md has no section [%s]"):format(version) end
  local kinds, current, entry = {}, nil, nil
  local function close() entry = nil end
  for line in (body .. "\n"):gmatch("([^\n]*)\n") do
    local kind = line:match("^### (.+)$")
    if kind then
      current = { name = kind, scopes = {}, order = {} }
      kinds[#kinds + 1] = current
      close()
    elseif current and line:match("^%- ") then
      local rest = line:sub(3)
      local scope, message = rest:match("^`([^`]+)`:%s*(.*)$")
      if not scope then scope, message = rest:match("^%a+%(([^)]+)%):%s*(.*)$") end
      scope = scope or "general"
      if not current.scopes[scope] then
        current.scopes[scope] = {}
        current.order[#current.order + 1] = scope
      end
      entry = { message }
      table.insert(current.scopes[scope], entry)
    elseif entry and line:match("^%s+%S") then
      entry[#entry + 1] = line
    elseif not line:match("%S") then
      close()
    end
  end
  local out = {}
  for _, k in ipairs(kinds) do
    if #k.order > 0 then
      table.sort(k.order)
      out[#out + 1] = "### " .. k.name .. "\n"
      for _, scope in ipairs(k.order) do
        out[#out + 1] = "#### " .. scope .. "\n"
        local lines = {}
        for _, e in ipairs(k.scopes[scope]) do lines[#lines + 1] = "- " .. table.concat(e, "\n") end
        out[#out + 1] = table.concat(lines, "\n") .. "\n"
      end
    end
  end
  if #out == 0 then return nil, ("the section [%s] of CHANGELOG.md has no entry"):format(version) end
  return table.concat(out, "\n"), nil
end

--- The default size limit of `release notes`: GitHub refuses a release body above 125000 characters, and the draft job
--- puts a short header before the notes, so the notes keep a wide margin below it.
M.DEFAULT_NOTES_LIMIT = 100000

local NOTES_CUT = "\n\n_These notes are cut to fit the size limit of a GitHub release: CHANGELOG.md lists every change._"

--- Cuts `notes` to at most `max` bytes, notice included, at a whole entry: the entry that holds the cut is dropped, and
--- so is a heading left without an entry. A text within the limit is returned unchanged. The section of a first release
--- holds the whole history of the project and exceeded the limit of GitHub (0.1.0rc1, 210000 characters).
---@param notes string
---@param max integer
---@return string notes
---@return boolean truncated
function M.limit_notes(notes, max)
  if #notes <= max then return notes, false end
  local head = notes:sub(1, math.max(max - #NOTES_CUT, 0))
  local last, init = nil, 1
  while true do
    local found = head:find("\n%- ", init)
    if not found then break end
    last, init = found, found + 1
  end
  head = last and head:sub(1, last - 1) or ""
  while true do
    local before = head
    head = head:gsub("%s+$", ""):gsub("\n#+ [^\n]*$", ""):gsub("^#+ [^\n]*$", "")
    if head == before then break end
  end
  return head .. NOTES_CUT, true
end

--- release notes [--out=<file>] [--max-bytes=<n>]: the grouped notes of the version of `VERSION`, written to `--out`
--- (default `.hecate/release/notes.md`), cut at a whole entry when they exceed `--max-bytes` (default
--- `DEFAULT_NOTES_LIMIT`; `data.truncated` tells).
---@param ctx { root: string, args: string[] }
---@return table
function M.notes(ctx)
  local util = require("lib.util")
  local out
  local max = M.DEFAULT_NOTES_LIMIT
  for i = 2, #ctx.args do
    out = ctx.args[i]:match("^%-%-out=(.+)$") or out
    local value = ctx.args[i]:match("^%-%-max%-bytes=(.*)$")
    if value then
      local number = math.tointeger(tonumber(value))
      if not number or number < 200 then return { ok = false, problems = { "--max-bytes takes a whole number of at least 200: " .. value } } end
      max = number
    end
  end
  local version = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  local changelog = read(ctx.root .. "/CHANGELOG.md")
  if not version then return { ok = false, problems = { "VERSION is missing or empty" } } end
  if not changelog then return { ok = false, problems = { "CHANGELOG.md is missing" } } end
  local notes, problem = M.release_notes(changelog, version)
  if not notes then return { ok = false, problems = { problem } } end
  local truncated
  notes, truncated = M.limit_notes(notes, max)
  local target = out and (out:match("^/") and out or (ctx.root .. "/" .. out)) or (ctx.root .. "/.hecate/release/notes.md")
  util.mkdir(target:match("^(.*)/[^/]*$"))
  local f = assert(io.open(target, "wb"))
  f:write(notes, "\n")
  f:close()
  return { ok = true, problems = {}, data = { file = target, truncated = truncated } }
end

--- `release publish-rocks --tag=<X.Y.Z[pre]-R> [--out=<dir>] [--dry-run] [--binary-rocks=<dir>]`: publishes the rocks of the
--- release on luarocks.org, each after the rocks it depends on (`release rocks`). The rockspec of a release is written under
--- `<out>` (default `.hecate/release/rockspecs`) from the `scm-1` rockspec of the package: the version of the release, and
--- `source.tag` the tag of the mirror (`unicode-data`: the version and the tag `v<Unicode version>`, ADR 0032). Every mirror
--- must already have its tag (`split.yml` pushes them on the tag of the release): nothing is uploaded otherwise. The key is read
--- by the shell from the environment variable `LUAROCKS_API_KEY` and written to the upload configuration of LuaRocks (never in an argument list), it never passes through this task. The meta-rock `hecate`
--- has no mirror: its rockspec takes the monorepo at the tag as source, with the paths of its modules prefixed by
--- `packages/hecate/` (OQ-157, owner decision of 2026-12-05). With `--binary-rocks=<dir>`, the `.rock` files of that directory (the binary
--- rocks of `release.yml`) are uploaded after the source rocks (`--binary-only`: only those). `--dry-run` writes the rockspecs and checks the mirrors only.
---@param ctx { root: string, args: string[], run?: fun(cmd: string): string, boolean }
---@return table
function M.publish_rocks(ctx)
  local util = require("lib.util")
  local sbom = require("lib.sbom")
  local plan = require("lib.rock_plan")
  local rockspec = require("lib.rockspec")
  local release_version = require("lib.release_version")
  local opts = {}
  for i = 2, #ctx.args do
    local key, value = ctx.args[i]:match("^%-%-([%w-]+)=(.*)$")
    if key then opts[key] = value elseif ctx.args[i] == "--dry-run" then opts["dry-run"] = true
    elseif ctx.args[i] == "--binary-only" then opts["binary-only"] = true
    else return { ok = false, problems = { "publish-rocks: unknown argument " .. ctx.args[i] } } end
  end
  if not opts.tag then return { ok = false, problems = { "usage: release publish-rocks --tag=<X.Y.Z[pre]-R> [--out=<dir>] [--dry-run] [--binary-rocks=<dir>]" } } end
  local base, revision = release_version.parse(opts.tag)
  if not base then
    return { ok = false, problems = { "publish-rocks: the tag must be X.Y.Z[pre]-R without a v: " .. opts.tag } }
  end
  local function abs(p) return p:match("^/") and p or (ctx.root .. "/" .. p) end
  local run = ctx.run or util.capture
  local unicode_version = (read(ctx.root .. "/packages/unicode-data/src/hecate/unicode_data/init.lua") or ""):match('unicode_version%s*=%s*"([%d%.]+)"')
  local packages, texts = {}, {}
  for _, dir in ipairs(util.list_dir(ctx.root .. "/packages")) do
    for _, file in ipairs(util.list_dir(ctx.root .. "/packages/" .. dir)) do
      if file:match("%.rockspec$") then
        local text = read(ctx.root .. "/packages/" .. dir .. "/" .. file) or ""
        local parsed = sbom.parse_rockspec(text)
        if parsed then packages[#packages + 1] = parsed texts[parsed.name] = text end
      end
    end
  end
  local order, problem = plan.order(packages)
  if not order then return { ok = false, problems = { problem } } end
  local out = abs(opts.out or ".hecate/release/rockspecs")
  util.mkdir(out)
  local jobs, skipped = {}, {}
  for _, name in ipairs(order) do
    do
      local version, tag, prefix = opts.tag, opts.tag, nil
      -- The meta-rock has no mirror: its source is the monorepo at the tag, and its modules sit in `packages/hecate/` (OQ-157).
      if name == "hecate" then prefix = "packages/hecate/" end
      if name == "hecate-unicode-data" then
        if not unicode_version then return { ok = false, problems = { "no unicode_version in packages/unicode-data" } } end
        version, tag = unicode_version .. "-" .. revision, "v" .. unicode_version
      end
      local text = rockspec.release_text(texts[name], version, tag, prefix)
      if not text then return { ok = false, problems = { name .. ": not an scm-1 rockspec with a source url" } } end
      local url = text:match('url%s*=%s*"git%+([^"]+)"')
      local file = ("%s/%s-%s.rockspec"):format(out, name, version)
      local f = io.open(file, "wb")
      if not f then return { ok = false, problems = { "cannot write " .. file } } end
      f:write(text)
      f:close()
      jobs[#jobs + 1] = { name = name, file = file, url = url, tag = tag, own_version = name == "hecate-unicode-data" }
    end
  end
  -- Every mirror has its tag, or nothing is uploaded (a half-published release is worse than a late one).
  local problems = {}
  for _, job in ipairs(jobs) do
    local answer, ok = run(("git ls-remote %s %s"):format(util.quote(job.url or ""), util.quote("refs/tags/" .. job.tag)))
    if not ok or not answer:find("refs/tags/", 1, true) then problems[#problems + 1] = ("%s has no tag %s yet (split.yml pushes it on the tag of the release)"):format(job.url or job.name, job.tag) end
  end
  if #problems > 0 then return { ok = false, problems = problems } end
  local uploaded = {}
  if not opts["dry-run"] then
    -- The key never travels in the argument list of `luarocks upload` (any process of the machine can read it there, S10): the
    -- shell writes it, from the environment, to the upload configuration LuaRocks reads (`--api-key` itself saves it there).
    local _, key_ok = run('test -n "$LUAROCKS_API_KEY" && (umask 077; f="$(dirname "$(luarocks config config_files.user.file)")/upload_config.lua"; '
      .. 'mkdir -p "$(dirname "$f")" && printf \'key = "%s"\\n\' "$LUAROCKS_API_KEY" > "$f") 2>&1')
    if not key_ok then return { ok = false, problems = { "LUAROCKS_API_KEY is not set, or the upload configuration of LuaRocks cannot be written" } } end
    local to_upload = opts["binary-only"] and {} or jobs
    for index, job in ipairs(to_upload) do
      io.stderr:write(("publish-rocks: uploading %s (%d of %d)\n"):format(job.name, index, #to_upload))
      local answer, ok = run(('luarocks upload %s 2>&1'):format(util.quote(job.file)))
      if ok then
        io.stderr:write(("publish-rocks: uploaded %s\n"):format(job.name))
        uploaded[#uploaded + 1] = job.name
      elseif job.own_version and answer:find("already exists on the server", 1, true) then
        -- luarocks.org keeps a revision for ever and refuses it a second time. `hecate-unicode-data` is versioned by Unicode,
        -- not by the framework: a release that does not change the Unicode version finds its revision already there. A rock
        -- of the lockstep is new at every release, so for it the same answer is a failure.
        skipped[#skipped + 1] = job.name
      else
        return { ok = false, problems = { ("luarocks upload %s failed (uploaded before: %s): %s"):format(job.name, table.concat(uploaded, ", "), answer) } }
      end
    end
    if opts["binary-rocks"] then
      local binary_files = {}
      for _, file in ipairs(util.list_dir(abs(opts["binary-rocks"]))) do
        if file:match("%.rock$") then binary_files[#binary_files + 1] = file end
      end
      for index, file in ipairs(binary_files) do
        do
          -- `luarocks upload <rockspec> [<rock>]`: the file after the rockspec is sent to the server as the rock of that
          -- version (the command names it a source rock, it is not checked); the rockspec is already there from the source
          -- upload, hence `--force`. The rockspec is the one written above for the package of the file name.
          local name, version = file:match("^(.-)%-(%d+%.%d+%.%d+[%w]*%-%d+)%.[%w_%-]+%.rock$")
          local spec = name and ("%s/%s-%s.rockspec"):format(out, name, version)
          if not (spec and util.exists(spec)) then
            return { ok = false, problems = { ("the binary rock %s has no rockspec of this release in %s"):format(file, out) } }
          end
          io.stderr:write(("publish-rocks: uploading the binary rock %s (%d of %d)\n"):format(file, index, #binary_files))
          local answer, ok = run(('luarocks upload --force %s %s 2>&1'):format(util.quote(spec), util.quote(abs(opts["binary-rocks"]) .. "/" .. file)))
          if not ok then return { ok = false, problems = { ("luarocks upload of the binary rock %s failed (source rocks uploaded: %s): %s"):format(file, table.concat(uploaded, ", "), answer) } } end
          io.stderr:write(("publish-rocks: uploaded the binary rock %s\n"):format(file))
          uploaded[#uploaded + 1] = file
        end
      end
    end
  end
  return { ok = true, problems = {}, data = { rocks = #jobs, uploaded = uploaded, skipped = skipped, dir = out } }
end

---@param ctx { root: string, args: string[], gates?: table<string, fun(ctx: table): table> }
---@return table
function M.run(ctx)
  local sub = ctx.args[1]
  if sub == "prepare" then return M.prepare(ctx) end
  if sub == "sbom" then return M.sbom(ctx) end
  if sub == "rocks" then return M.rocks(ctx) end
  if sub == "sign" then return M.sign(ctx) end
  if sub == "notes" then return M.notes(ctx) end
  if sub == "packages" then return M.packages(ctx) end
  if sub == "sign-packages" then return M.sign_packages(ctx) end
  if sub == "publish-rocks" then return M.publish_rocks(ctx) end
  if sub ~= "verify" then
    return { ok = false, problems = { "usage: release verify [--skip-gates] | release prepare <X.Y.Z[pre]> | release sbom [--out=<file>] | release rocks [--plan] | release notes [--out=<file>] | release sign <dir> | release sign-packages <dir> | release publish-rocks --tag=<X.Y.Z[pre]-R> | release packages <dir> [--tag=<X.Y.Z[pre]-R>]  (binaries is not implemented yet)" } }
  end
  local skip = false
  for _, a in ipairs(ctx.args) do if a == "--skip-gates" then skip = true end end
  local problems = {}
  local version = (read(ctx.root .. "/VERSION") or ""):match("^%s*(%S+)")
  if not version then return { ok = false, problems = { "VERSION is missing or empty" } } end
  if not skip then
    for _, gate in ipairs(M.GATES) do
      local task = ctx.gates and ctx.gates[gate]
      if not task then
        local ok, loaded = pcall(require, "tasks." .. gate:gsub("-", "_"))
        task = ok and loaded.run or nil
      end
      if task then
        local report = task({ root = ctx.root, args = {} })
        if not report.ok then
          for _, p in ipairs(report.problems) do problems[#problems + 1] = gate .. ": " .. p end
        end
      end
    end
  end
  local changelog = read(ctx.root .. "/CHANGELOG.md")
  if not changelog then
    problems[#problems + 1] = "CHANGELOG.md is missing"
  else
    for _, p in ipairs(M.changelog_problems(changelog, version)) do problems[#problems + 1] = p end
  end
  local matrix = read(ctx.root .. "/website/user/en/reference/compatibility.md")
  if not matrix then
    problems[#problems + 1] = "website/user/en/reference/compatibility.md is missing"
  else
    local lua_line = (changelog or ""):match("## %[" .. version:gsub("%p", "%%%0") .. "%][^\n]-Lua%s+(%d+%.%d+)") or "5.5"
    for _, p in ipairs(M.compatibility_problems(matrix, version, lua_line)) do problems[#problems + 1] = p end
  end
  local proposed = M.proposed(read(ctx.root .. "/docs/adr/README.md") or "")
  return { ok = #problems == 0, problems = problems, data = { version = version, proposed = proposed } }
end

return M
