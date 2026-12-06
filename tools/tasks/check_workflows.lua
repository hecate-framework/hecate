-- check-workflows: validates the GitHub workflow files with `actionlint` (pinned below, sha256 checked, installed into
-- `spikes/actionlint/`, git-ignored). It lints (1) `.github/workflows/*.yml`, (2) the workflows that `hecate generate workflow`
-- writes (every kind, the optional parts on), generated in a scratch directory by a child Lua process that loads the pure
-- template module `hecate.cli.templates.workflows` (the task inspects it as a file source, it does not link it), and (3)
-- the setup action `packages/actions/setup/action.yml`, through a scratch workflow that uses it as a local action (actionlint
-- reads the metadata of a local action and checks the inputs). Needs network access to github.com on first use.
-- Linux-x64, macOS-arm64 and Windows-x64 only; any other host gets an explicit error (use an `actionlint` on PATH instead).
-- ShellCheck ignores a `# shellcheck disable=` directive on the first line of a `run:` script as actionlint feeds it,
-- and a directive further down covers one command only; these notes are intentional in our scripts, so they are
-- ignored for every workflow: SC2086 (package and option lists are split on purpose), SC2129 (one redirection per
-- output line keeps `>> "$GITHUB_OUTPUT"` readable), SC2012 (`ls` on plain asset names). The GitHub-hosted runner label `windows-11-arm` is valid but unknown to the pinned
-- actionlint.
local IGNORED_NOTES = "shellcheck reported issue in this script: SC(2086|2129|2012):"
  .. "|label \"windows-11-arm\" is unknown"

local util = require("lib.util")

local VERSION = "1.7.7"
local PINS = {
  ["Linux-X64"] = { asset = "linux_amd64.tar.gz", sha = "023070a287cd8cccd71515fedc843f1985bf96c436b7effaecce67290e7e0757" },
  ["macOS-ARM64"] = { asset = "darwin_arm64.tar.gz", sha = "2693315b9093aeacb4ebd91a993fea54fc215057bf0da2659056b4bc033873db" },
  ["Windows-X64"] = { asset = "windows_amd64.zip", sha = "7f12f1801bca3d480d67aaf7774f4c2a6359a3ca8eebe382c95c10c9704aa731" },
}

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

local function runner_name()
  if util.is_windows() then return "Windows-X64" end
  local uname = util.capture("uname -sm") or ""
  if uname:find("^Linux") and uname:find("x86_64") then return "Linux-X64" end
  if uname:find("^Darwin") and uname:find("arm64") then return "macOS-ARM64" end
  return nil
end

local function windows_path(path) return (path:gsub("/", "\\")) end

--- Installs the pinned actionlint when it is not on PATH. Returns the command or nil and a problem.
local function ensure(root)
  local exe = util.is_windows() and "actionlint.exe" or "actionlint"
  local dir = root .. "/spikes/actionlint"
  local path = dir .. "/" .. exe
  if read(dir .. "/.version") and (read(dir .. "/.version"):match("^%S+") == VERSION) and util.exists(path) then return util.quote(path) end
  local runner = runner_name()
  local pin = runner and PINS[runner]
  if not pin then
    local _, found = util.capture(util.is_windows() and "actionlint -version 2>nul" or "actionlint -version 2>/dev/null")
    if found then return "actionlint" end
    return nil, "no pinned actionlint for this platform and none on PATH"
  end
  local file = ("actionlint_%s_%s"):format(VERSION, pin.asset)
  local archive = dir .. "/" .. file
  util.mkdir(dir)
  local url = ("https://github.com/rhysd/actionlint/releases/download/v%s/%s"):format(VERSION, file)
  local out, ok = util.capture(("curl -fsSL --retry 5 --retry-all-errors --retry-delay 5 -o %s \"%s\" 2>&1"):format(util.quote(archive), url))
  if not ok then return nil, "download failed (is github.com allowed?): " .. out end
  local digest
  if util.is_windows() then
    digest = util.capture(("certutil -hashfile %s SHA256"):format(util.quote(windows_path(archive)))):match("\n(%x[%x ]+)\r?\n")
    digest = digest and digest:gsub(" ", "")
  else
    digest = util.capture(("(sha256sum %s || shasum -a 256 %s) 2>/dev/null"):format(util.quote(archive), util.quote(archive))):match("^(%x+)")
  end
  if digest ~= pin.sha then
    os.remove(archive)
    return nil, ("sha256 mismatch for %s: expected %s, got %s"):format(file, pin.sha, tostring(digest))
  end
  out, ok = util.capture(("%s -xf %s -C %s 2>&1"):format(util.tar_command(), util.quote(archive), util.quote(dir)))
  os.remove(archive)
  if not ok then return nil, "extraction failed: " .. out end
  write(dir .. "/.version", VERSION .. "\n")
  return util.quote(path)
end

-- A scratch workflow that uses the setup action as a local action, with its required input.
local SETUP_WORKFLOW = [[
name: setup-action
on: push
permissions:
  contents: read
jobs:
  setup:
    runs-on: ubuntu-latest
    steps:
      - uses: ./packages/actions/setup
        with:
          version: "0.0.0-1"
]]

local GENERATE = [[
package.path = %q .. "/packages/core/src/?.lua;" .. %q .. "/packages/core/src/?/init.lua;" ..
  %q .. "/packages/cli/src/?.lua;" .. %q .. "/packages/cli/src/?/init.lua;" .. package.path
local w = require("hecate.cli.templates.workflows")
local p = { hecate_version = "0.1.0", contract = true, doc = true }
local function out(name, text) local f = assert(io.open(%q .. "/.github/workflows/" .. name, "wb")); f:write(text); f:close() end
out("generated-ci.yml", w.ci(p))
out("generated-contract.yml", w.contract(p))
out("generated-docs.yml", w.docs_pages(p))
]]

return {
  description = "validate the workflow files (repository, generated and the setup action) with the pinned actionlint",
  run = function(ctx)
    local command, problem = ensure(ctx.root)
    if not command then return { ok = false, problems = { problem } } end

    local scratch = util.make_temp_dir(ctx.root .. "/.hecate/tmp", "check-workflows")
    if not scratch then return { ok = false, problems = { "cannot create a scratch directory under .hecate/tmp" } } end
    util.mkdir(scratch .. "/.github/workflows")
    util.mkdir(scratch .. "/packages/actions/setup")
    local action = read(ctx.root .. "/packages/actions/setup/action.yml")
    if not action then util.remove_tree(scratch); return { ok = false, problems = { "cannot read packages/actions/setup/action.yml" } } end
    write(scratch .. "/packages/actions/setup/action.yml", action)
    write(scratch .. "/.github/workflows/setup-action.yml", SETUP_WORKFLOW)

    local root = ctx.root:gsub("\\", "/")
    local script = scratch .. "/generate.lua"
    write(script, GENERATE:format(root, root, root, root, scratch:gsub("\\", "/")))
    local out, ok = util.capture(("%s %s 2>&1"):format(util.quote(util.interpreter()), util.quote(script)))
    if not ok then util.remove_tree(scratch); return { ok = false, problems = { "cannot generate the workflows: " .. out } } end
    os.remove(script)

    local problems = {}
    local report = {}
    for _, spec in ipairs({ { ctx.root, "repository workflows" }, { scratch, "generated workflows and setup action" } }) do
      local files = {}
      for _, name in ipairs(util.list_dir(spec[1] .. "/.github/workflows")) do
        if name:match("%.ya?ml$") then files[#files + 1] = util.quote(spec[1] .. "/.github/workflows/" .. name) end
      end
      report[#report + 1] = ("%s: %d files"):format(spec[2], #files)
      local text, passed = util.capture(("%s -no-color -ignore %s %s 2>&1"):format(command, util.quote(IGNORED_NOTES), table.concat(files, " ")))
      if not passed then problems[#problems + 1] = spec[2] .. ":\n" .. text end
    end
    util.remove_tree(scratch)
    return { ok = #problems == 0, problems = problems, report = report }
  end,
}
