-- check-mirrors: verifies that the read-only mirrors (ADR 0017) equal the split of the monorepo.
-- Usage: check-mirrors [--package <p>]... [--ref <r>] [--tag <release>]... [--org <o>] [--remote-base <url>]
--                      [--engine=auto|splitsh-lite|subtree] [--settings]
--   For each package: the `main` of the mirror equals the split of `--ref` (default HEAD, the branch mode of `split`), and
--   every `--tag` (a release version) equals the split at that tag (the tag of the mirror is the release version,
--   `v<Unicode version>` for `unicode-data`). A mirror tag that exists elsewhere is a problem; a tag missing from the
--   mirror is a problem too. `--settings` also compares the repository settings (`lib/mirrors.lua`) through the GitHub
--   CLI. Nothing is pushed or changed. The repository must be complete (not shallow).
-- `ctx.remote_sha(url, ref)` and `ctx.api` replace `git ls-remote` and `gh` in tests.
local util = require("lib.util")
local split = require("tasks.split")
local mirrors = require("lib.mirrors")
local mirrors_task = require("tasks.mirrors")

local M = {
  description = "verify that the read-only mirrors equal the split of the monorepo, and that their settings are correct (ADR 0017)",
}

local USAGE = "usage: check-mirrors [--package p]... [--ref r] [--tag release]... [--org o] [--remote-base url] [--engine=auto|splitsh-lite|subtree] [--settings]"

--- Parses the arguments; nil and a message when they are wrong.
---@param args string[]
---@return table? options
---@return string? err
function M.parse_args(args)
  local o = { packages = {}, tags = {}, ref = "HEAD", engine = "auto", org = split.DEFAULT_ORG, settings = false }
  local i = 1
  local function value(inline)
    if inline then return inline end
    i = i + 1
    return args[i]
  end
  while i <= #args do
    local name, inline = args[i]:match("^(%-%-[%w%-]+)=(.*)$")
    name = name or args[i]
    if name == "--package" then
      local v = value(inline)
      if not v or v == "" then return nil, "--package needs a name" end
      o.packages[#o.packages + 1] = v
    elseif name == "--ref" then
      o.ref = value(inline)
      if not o.ref or o.ref == "" then return nil, "--ref needs a value" end
    elseif name == "--tag" then
      local v = value(inline)
      if not v or not require("lib.release_version").parse(v) then return nil, "--tag needs a release version (0.1.0-1, no 'v')" end
      o.tags[#o.tags + 1] = v
    elseif name == "--engine" then
      o.engine = value(inline)
      if o.engine ~= "auto" and o.engine ~= "subtree" and o.engine ~= "splitsh-lite" then return nil, "--engine is auto, splitsh-lite or subtree" end
    elseif name == "--org" then
      o.org = value(inline)
      if not o.org or not o.org:match("^[%w][%w%-]*$") then return nil, "--org needs an organisation name" end
    elseif name == "--remote-base" then
      o.remote_base = value(inline)
      if not o.remote_base or o.remote_base == "" then return nil, "--remote-base needs a URL or a directory" end
    elseif name == "--settings" and not inline then
      o.settings = true
    else
      return nil, ("unknown argument '%s'"):format(args[i])
    end
    i = i + 1
  end
  return o
end

--- The SHA of a ref of a remote, "" when the ref does not exist; nil and a message when the remote cannot be read.
---@param url string
---@param ref string
---@return string? sha
---@return string? err
function M.ls_remote(url, ref)
  local out, ok = util.capture(("git ls-remote %s %s 2>&1"):format(split.q(url), split.q(ref)))
  if not ok then return nil, ("cannot read %s: %s"):format(url, (out:gsub("%s+$", ""))) end
  return out:match("^(%x+)%s+" .. ref:gsub("%p", "%%%0") .. "%s*$") or ""
end

local function mirror_url(options, mirror)
  local base = options.remote_base or ("https://github.com/" .. options.org)
  return ("%s/%s.git"):format(base:gsub("/$", ""), mirror)
end

--- Compares the entries of one split report with the mirror; appends to `problems` and `lines`.
local function compare(ctx, options, report, label, problems, lines)
  local remote_sha = ctx.remote_sha or M.ls_remote
  for _, entry in ipairs(report.data and report.data.packages or {}) do
    local ref = entry.tag and ("refs/tags/" .. entry.tag) or "refs/heads/main"
    local status
    if not entry.commit then
      status = "not split"
    else
      local actual, err = remote_sha(mirror_url(options, entry.mirror), ref)
      if not actual then
        problems[#problems + 1] = err
        status = "unreadable"
      elseif actual == "" then
        problems[#problems + 1] = ("%s has no %s (expected %s)"):format(entry.mirror, ref:gsub("^refs/%a+/", ""), entry.commit)
        status = "missing"
      elseif actual ~= entry.commit then
        if entry.tag and entry.package == split.UNICODE_PACKAGE then
          status = "kept" -- the Unicode version tag is never moved (ADR 0032)
        else
          problems[#problems + 1] = ("%s %s is %s, expected %s (the split of %s)"):format(entry.mirror, ref:gsub("^refs/%a+/", ""), actual, entry.commit, label)
          status = "differs"
        end
      else
        status = "equal"
      end
    end
    lines[#lines + 1] = ("%-24s %-14s %s"):format(entry.mirror, entry.tag or "main", status)
  end
end

function M.run(ctx)
  local options, perr = M.parse_args(ctx.args or {})
  if not options then return { ok = false, problems = { perr .. "\n" .. USAGE } } end
  local problems, lines = {}, {}
  local refs = { { ref = options.ref, label = options.ref } }
  for _, tag in ipairs(options.tags) do refs[#refs + 1] = { ref = tag, label = "tag " .. tag } end
  for _, item in ipairs(refs) do
    local split_ctx = {
      root = ctx.root,
      options = { packages = options.packages, ref = item.ref, push = false, engine = options.engine, org = options.org, remote_base = options.remote_base },
    }
    split_ctx.scratch = util.make_temp_dir(ctx.root .. "/.hecate/tmp", "check-mirrors")
    if not split_ctx.scratch then return { ok = false, problems = { "cannot create a directory under .hecate/tmp" } } end
    local report = split.execute(split_ctx)
    util.remove_tree(split_ctx.scratch)
    if not report.data then
      for _, p in ipairs(report.problems) do problems[#problems + 1] = p end
    else
      for _, p in ipairs(report.problems) do problems[#problems + 1] = ("%s: %s"):format(item.label, p) end
      compare(ctx, options, report, item.label, problems, lines)
    end
  end
  if options.settings then
    local api = ctx.api or mirrors_task.gh_api(options.org)
    local packages = #options.packages > 0 and (mirrors.partition(options.packages)) or mirrors_task.packages(ctx.root)
    for _, package in ipairs(packages) do
      local name = split.mirror_name(package)
      local f = io.open(("%s/packages/%s/README.md"):format(ctx.root, package), "rb")
      local text = f and f:read("a")
      if f then f:close() end
      local actual, gerr = api.get(name)
      if not actual then
        problems[#problems + 1] = ("%s: %s"):format(name, gerr)
      else
        for _, d in ipairs((mirrors.diff(mirrors.desired(package, text), actual))) do problems[#problems + 1] = ("%s: %s"):format(name, d) end
      end
    end
  end
  return { ok = #problems == 0, problems = problems, output = table.concat(lines, "\n") }
end

return M
