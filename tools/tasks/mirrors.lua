-- mirrors: the GitHub repositories of the read-only mirrors (ADR 0017).
-- Usage: mirrors ensure [--package <p>]... [--org <o>] [--dry-run]
--   ensure  creates the missing repository `<org>/hecate-<package>` and applies the settings of `lib/mirrors.lua`
--           (issues, wiki, projects and discussions off, description, homepage, topics). Idempotent. Needs the GitHub
--           CLI `gh` and a token that may administer the organisation's repositories (`GH_TOKEN`), never the default
--           `GITHUB_TOKEN` of a workflow. `--dry-run` only reports what it would do.
-- The API is `ctx.api` when given (tests), else the `gh` executable.
local util = require("lib.util")
local mirrors = require("lib.mirrors")

local M = {
  description = "create the read-only mirror repositories and apply their settings (ADR 0017)",
}

local function q(s) return util.quote(s) end

--- The API of the GitHub CLI. Each function returns a value, or nil and a message.
---@param org string
---@return table
function M.gh_api(org)
  local api = {}
  local function gh(args)
    local out = util.capture("gh api " .. args .. " 2>&1")
    return out
  end
  function api.get(name)
    local out = gh(("repos/%s/%s --jq %s"):format(org, name,
      q('[.description // "", .homepage // "", .has_issues, .has_wiki, .has_projects, .has_discussions, .archived] | map(tostring) | join("\\u001f")')))
    if out:find("Not Found", 1, true) or out:find("HTTP 404", 1, true) then return nil, "missing" end
    local fields = {}
    for f in (out:gsub("[\r\n]+$", "") .. "\31"):gmatch("(.-)\31") do fields[#fields + 1] = f end
    if #fields ~= 7 then return nil, "cannot read " .. name .. ": " .. out end
    local topics_out = gh(("repos/%s/%s/topics --jq %s"):format(org, name, q('.names | join(",")')))
    local topics = {}
    for t in topics_out:gmatch("[^,\r\n]+") do topics[#topics + 1] = t end
    local function bool(s) return s == "true" end
    return {
      description = fields[1], homepage = fields[2], has_issues = bool(fields[3]), has_wiki = bool(fields[4]),
      has_projects = bool(fields[5]), has_discussions = bool(fields[6]), archived = bool(fields[7]), topics = topics,
    }
  end
  function api.create(name, settings)
    local out = gh(("-X POST orgs/%s/repos -f name=%s -f description=%s -f homepage=%s -F private=false -F has_issues=%s -F has_wiki=false -F has_projects=false --silent")
      :format(org, q(name), q(settings.description), q(settings.homepage), tostring(settings.has_issues)))
    if out:find("HTTP %d%d%d") then return nil, out end
    return true
  end
  function api.patch(name, settings, keys)
    local parts = {}
    for _, k in ipairs(keys) do
      local v = settings[k]
      parts[#parts + 1] = type(v) == "boolean" and ("-F %s=%s"):format(k, tostring(v)) or ("-f %s=%s"):format(k, q(v))
    end
    local out = gh(("-X PATCH repos/%s/%s %s --silent"):format(org, name, table.concat(parts, " ")))
    if out:find("HTTP %d%d%d") then return nil, out end
    return true
  end
  function api.set_topics(name, topics)
    local parts = {}
    for _, t in ipairs(topics) do parts[#parts + 1] = "-f " .. q("names[]=" .. t) end
    local out = gh(("-X PUT repos/%s/%s/topics %s --silent"):format(org, name, table.concat(parts, " ")))
    if out:find("HTTP %d%d%d") then return nil, out end
    return true
  end
  return api
end

--- The packages of a checkout, sorted.
---@param root string
---@return string[]
function M.packages(root)
  local names = {}
  for _, name in ipairs(util.list_dir(root .. "/packages")) do
    if util.is_dir(root .. "/packages/" .. name) then names[#names + 1] = name end
  end
  table.sort(names)
  return (mirrors.partition(names))
end

local function readme(root, package)
  local f = io.open(("%s/packages/%s/README.md"):format(root, package), "rb")
  local text = f and f:read("a")
  if f then f:close() end
  return text
end

--- Parses `ensure [--package p]... [--org o] [--dry-run]`.
---@param args string[]
---@return table? options
---@return string? err
function M.parse_args(args)
  if args[1] ~= "ensure" then return nil, "the command is 'ensure'" end
  local o = { packages = {}, org = mirrors.ORG, dry_run = false }
  local i = 2
  while i <= #args do
    local a = args[i]
    if a == "--package" then
      i = i + 1
      if not args[i] or args[i] == "" then return nil, "--package needs a name" end
      o.packages[#o.packages + 1] = args[i]
    elseif a == "--org" then
      i = i + 1
      if not args[i] or not args[i]:match("^[%w][%w%-]*$") then return nil, "--org needs an organisation name" end
      o.org = args[i]
    elseif a == "--dry-run" then
      o.dry_run = true
    else
      return nil, ("unknown argument '%s'"):format(a)
    end
    i = i + 1
  end
  return o
end

function M.run(ctx)
  local options, err = M.parse_args(ctx.args or {})
  if not options then return { ok = false, problems = { err .. "\nusage: mirrors ensure [--package p]... [--org o] [--dry-run]" } } end
  local api = ctx.api or M.gh_api(options.org)
  local packages = #options.packages > 0 and (mirrors.partition(options.packages)) or M.packages(ctx.root)
  local problems, lines, data = {}, {}, {}
  local targets = {}
  for _, package in ipairs(packages) do
    targets[#targets + 1] = { package = package, name = "hecate-" .. package, want = mirrors.desired(package, readme(ctx.root, package)) }
  end
  if #options.packages == 0 then -- the tap is ensured with the whole set, not with a selection of packages
    targets[#targets + 1] = { package = "(tap)", name = mirrors.TAP, want = mirrors.tap_desired() }
  end
  for _, target in ipairs(targets) do
    local package, name, want = target.package, target.name, target.want
    local actual, gerr = api.get(name)
    local status
    if not actual and gerr == "missing" then
      if options.dry_run then
        status = "would create"
      else
        local ok, cerr = api.create(name, want)
        if not ok then problems[#problems + 1] = ("%s: create failed: %s"):format(name, cerr) end
        status = ok and "created" or "failed"
        if ok then actual = {}; actual.topics = {} end
      end
      if actual and not options.dry_run then
        local _, keys = mirrors.diff(want, { topics = {} })
        local ok, perr = api.patch(name, want, keys)
        if ok then ok, perr = api.set_topics(name, want.topics) end
        if not ok then problems[#problems + 1] = ("%s: settings failed: %s"):format(name, perr); status = "failed" end
      end
    elseif not actual then
      problems[#problems + 1] = ("%s: %s"):format(name, gerr)
      status = "failed"
    else
      local diffs, keys, topics = mirrors.diff(want, actual)
      if #diffs == 0 then
        status = "up-to-date"
      elseif options.dry_run then
        status = "would update"
      else
        local ok, perr = true, nil
        if #keys > 0 then ok, perr = api.patch(name, want, keys) end
        if ok and topics then ok, perr = api.set_topics(name, want.topics) end
        if not ok then problems[#problems + 1] = ("%s: update failed: %s"):format(name, perr) end
        status = ok and "updated" or "failed"
      end
    end
    data[#data + 1] = { package = package, mirror = name, status = status }
    lines[#lines + 1] = ("%-24s %s"):format(name, status)
  end
  return { ok = #problems == 0, problems = problems, data = data, output = table.concat(lines, "\n") }
end

return M
