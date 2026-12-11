-- split: splits `packages/<name>` of the monorepo into the history of its read-only mirror
-- `<org>/hecate-<name>` (ADR 0017), injects `.github/mirror-template/`, and optionally pushes the result.
-- Usage: split [--package <p>]... [--ref <r>] [--push] [--engine=auto|splitsh-lite|subtree] [--org=<o>]
--              [--remote-base=<url>]
--   --package   a package to split (repeatable; default: every directory of `packages/` at the ref). The meta-rock `hecate`
--               has no mirror (ADR 0017): it is skipped, with a note, whether it is named or not.
--   --ref       the commit-ish to split (default HEAD). A ref that is a release version (`0.1.0-1`, no `v`, the grammar of
--               `lib/release_version.lua`) is the tag mode: the result is the tag of that name in each mirror (the same tag in
--               every mirror). Any other ref is the branch mode: the result is the branch `main` of each mirror.
--               The `unicode-data` mirror is tagged with the Unicode version (`v18.0.0`, ADR 0032), read from
--               `packages/unicode-data/tests/external.lua` at the ref, not with the version of the release.
--   --push      push the result to `<remote-base>/hecate-<name>.git` (default base `https://github.com/<org>`, org
--               `hecate-framework`). Without it nothing leaves the machine: the result is only kept in the local reference
--               `refs/hecate/mirrors/<package>/heads/main` or `.../tags/<tag>` of the repository.
--   --engine    `splitsh-lite` (pinned, OQ-17) when it is installed, else `git subtree split`, which yields the same commit
--               SHAs (spike OQ-17); `auto` (the default) takes the first available.
--
-- What is produced, deterministically (a function of the ref, the org and the engine-independent split only):
--   1. the history of `packages/<name>` rewritten at the root (what the engine does: author, committer and dates are kept);
--   2. one more commit on top whose tree adds the files of `.github/mirror-template/` of the ref (its own `README.md`
--      excepted) with `{{package}}`, `{{rock}}` and `{{org}}` substituted, author and committer `hecate-mirrors[bot]`, and
--      the date of the split tip. The mirror's tip is that commit, so a mirror's `main` moves by a forced push (the
--      parent of the tip changes at every new split); the tags are never moved: a tag that exists in the mirror at another
--      commit is a failure, except for `unicode-data`, whose tag (the Unicode version) is kept as it is.
-- The repository must be complete (not shallow). Standard library only, plus `git` (and `git subtree`, or `splitsh-lite`).
local util = require("lib.util")
local release_version = require("lib.release_version")
local mirrors = require("lib.mirrors")

local M = {
  description = "split packages/<name> into the read-only mirror histories (ADR 0017, OQ-17), inject the mirror template, optionally push",
}

local windows = util.is_windows()

M.DEFAULT_ORG = "hecate-framework"
-- The GitHub App that pushes the mirrors: its noreply address makes GitHub show the icon of the App next to the commit.
M.MIRROR_IDENTITY = { name = "hecate-mirrors[bot]", email = "364794788+hecate-mirrors[bot]@users.noreply.github.com" }
M.TEMPLATE_DIR = ".github/mirror-template"
M.UNICODE_PACKAGE = "unicode-data"

--- Quotes one shell argument; unlike `util.quote` it never turns `/` into `\` (these are refs and refspecs, not paths).
---@param s string
---@param on_windows? boolean
---@return string
function M.q(s, on_windows)
  if on_windows == nil then on_windows = windows end
  if on_windows then return '"' .. s:gsub('"', '""') .. '"' end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

--- The shell prefix that sets environment variables for one command (`A='x' B='y' ` or `set "A=x"&& set "B=y"&& `).
---@param env table<string, string>
---@param on_windows? boolean
---@return string
function M.env_prefix(env, on_windows)
  if on_windows == nil then on_windows = windows end
  local keys = {}
  for k in pairs(env) do keys[#keys + 1] = k end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    out[#out + 1] = on_windows and ('set "%s=%s"&& '):format(k, env[k]) or ("%s=%s "):format(k, M.q(env[k], false))
  end
  return table.concat(out)
end

--- Parses the arguments; nil and a message when they are wrong.
---@param args string[]
---@return table? options
---@return string? err
function M.parse_args(args)
  local o = { packages = {}, ref = "HEAD", push = false, engine = "auto", org = M.DEFAULT_ORG }
  local i = 1
  local function value(name, inline)
    if inline then return inline end
    i = i + 1
    return args[i]
  end
  while i <= #args do
    local a = args[i]
    local name, inline = a:match("^(%-%-[%w%-]+)=(.*)$")
    name = name or a
    if name == "--package" then
      local v = value(name, inline)
      if not v or v == "" then return nil, "--package needs a name" end
      o.packages[#o.packages + 1] = v
    elseif name == "--ref" then
      o.ref = value(name, inline)
      if not o.ref or o.ref == "" then return nil, "--ref needs a value" end
    elseif name == "--push" and not inline then
      o.push = true
    elseif name == "--engine" then
      o.engine = value(name, inline)
      if o.engine ~= "auto" and o.engine ~= "subtree" and o.engine ~= "splitsh-lite" then
        return nil, "--engine is auto, splitsh-lite or subtree"
      end
    elseif name == "--org" then
      o.org = value(name, inline)
      if not o.org or not o.org:match("^[%w][%w%-]*$") then return nil, "--org needs an organisation name" end
    elseif name == "--remote-base" then
      o.remote_base = value(name, inline)
      if not o.remote_base or o.remote_base == "" then return nil, "--remote-base needs a URL or a directory" end
    else
      return nil, ("unknown argument '%s'"):format(a)
    end
    i = i + 1
  end
  return o
end

--- The name of the tag of a mirror: the release version, or `v<Unicode version>` for `unicode-data` (ADR 0032).
---@param package string
---@param version string   the release tag, `X.Y.Z[pre]-R`
---@param unicode_version? string   `18.0.0`
---@return string
function M.tag_name(package, version, unicode_version)
  if package == M.UNICODE_PACKAGE then return "v" .. tostring(unicode_version) end
  return version
end

--- Replaces the placeholders of the mirror template.
---@param text string
---@param package string
---@param org string
---@return string
function M.substitute(text, package, org)
  local values = { package = package, rock = "hecate-" .. package, org = org }
  return (text:gsub("{{(%a+)}}", function(k) return values[k] end))
end

--- The name of a mirror repository.
---@param package string
---@return string
function M.mirror_name(package) return "hecate-" .. package end

-- Runs a command; stderr goes to a file so that the standard output of git stays machine-readable.
local function run(ctx, cmd)
  local err_file = ctx.scratch .. "/stderr.txt"
  local p = io.popen(cmd .. " 2>" .. M.q(err_file), "r")
  if not p then return "", false, "cannot run " .. cmd end
  local out = p:read("a")
  local ok = p:close() == true
  local f = io.open(err_file, "rb")
  local err = f and f:read("a") or ""
  if f then f:close() end
  return out, ok, (err:gsub("%s+$", ""))
end

local function git(ctx, args, env)
  local prefix = env and M.env_prefix(env) or ""
  return run(ctx, prefix .. "git -C " .. M.q(ctx.root) .. " " .. args)
end

local function trim(s) return (s:gsub("%s+$", ""):gsub("^%s+", "")) end

local function command_exists(name)
  local cmd = windows and ("where %s >nul 2>&1"):format(name) or ("command -v %s >/dev/null 2>&1"):format(name)
  return os.execute(cmd) == true
end

--- The split of one prefix at a commit: the SHA of the rewritten tip, or nil and a message.
local function split_prefix(ctx, engine, prefix, commit)
  if engine == "splitsh-lite" then
    local out, ok, err = run(ctx, ("splitsh-lite --prefix=%s --origin=%s --path=%s"):format(M.q(prefix), M.q(commit), M.q(ctx.root)))
    local sha = trim(out):match("(%x+)$")
    if not ok or not sha then return nil, "splitsh-lite failed: " .. (err ~= "" and err or trim(out)) end
    return sha
  end
  local out, ok, err = git(ctx, ("subtree split --prefix=%s %s"):format(M.q(prefix), M.q(commit)))
  local sha
  for line in out:gmatch("[^\r\n]+") do sha = line:match("^(%x+)$") or sha end
  if not ok or not sha or (#sha ~= 40 and #sha ~= 64) then
    return nil, "git subtree split failed: " .. (err ~= "" and err or trim(out))
  end
  return sha
end

--- The files of the mirror template at a commit: { { path = "READ-ONLY.md", text = "..." }, ... }, sorted by path.
local function template_files(ctx, commit)
  local out, ok = git(ctx, ("ls-tree -r --name-only -z %s -- %s"):format(M.q(commit), M.q(M.TEMPLATE_DIR)))
  if not ok then return nil, "cannot list " .. M.TEMPLATE_DIR end
  local files = {}
  for path in out:gmatch("([^%z]+)") do
    local relative = path:sub(#M.TEMPLATE_DIR + 2)
    if relative ~= "README.md" then
      local text, shown = git(ctx, ("show %s"):format(M.q(commit .. ":" .. path)))
      if not shown then return nil, "cannot read " .. path end
      files[#files + 1] = { path = relative, text = text }
    end
  end
  table.sort(files, function(a, b) return a.path < b.path end)
  return files
end

--- Adds the mirror files on top of a split tip; returns the SHA of the new commit.
local function inject(ctx, package, tip, files)
  local index = ctx.scratch .. "/index-" .. package
  local env = { GIT_INDEX_FILE = index }
  local _, ok, err = git(ctx, "read-tree " .. M.q(tip), env)
  if not ok then return nil, "read-tree failed: " .. err end
  for n, file in ipairs(files) do
    local blob_path = ("%s/blob-%s-%d"):format(ctx.scratch, package, n)
    local f = assert(io.open(blob_path, "wb"))
    f:write(M.substitute(file.text, package, ctx.options.org))
    f:close()
    local sha, hashed, herr = git(ctx, "hash-object -w " .. M.q(blob_path))
    if not hashed then return nil, "hash-object failed: " .. herr end
    local _, added, aerr = git(ctx, ("update-index --add --cacheinfo 100644,%s,%s"):format(trim(sha), M.q(file.path)), env)
    if not added then return nil, "update-index failed: " .. aerr end
  end
  local tree, wrote, werr = git(ctx, "write-tree", env)
  if not wrote then return nil, "write-tree failed: " .. werr end
  local when = trim((git(ctx, "log -1 --format=%ct " .. M.q(tip))))
  local who = M.MIRROR_IDENTITY
  local commit_env = {
    GIT_AUTHOR_NAME = who.name, GIT_AUTHOR_EMAIL = who.email, GIT_AUTHOR_DATE = when .. " +0000",
    GIT_COMMITTER_NAME = who.name, GIT_COMMITTER_EMAIL = who.email, GIT_COMMITTER_DATE = when .. " +0000",
  }
  local sha, committed, cerr = git(ctx, ("commit-tree %s -p %s -m %s"):format(M.q(trim(tree)), M.q(tip), M.q("chore: read-only mirror files")), commit_env)
  if not committed then return nil, "commit-tree failed: " .. cerr end
  return trim(sha)
end

local function remote_sha(ctx, url, ref)
  local out, ok, err = git(ctx, ("ls-remote %s %s"):format(M.q(url), M.q(ref)))
  if not ok then return nil, "cannot read " .. url .. ": " .. err end
  return out:match("^(%x+)%s+" .. ref:gsub("%p", "%%%0") .. "%s*$") or "", nil
end

--- Pushes one result; returns the status and a problem message when it failed.
local function push(ctx, entry, url)
  if entry.tag then
    local ref = "refs/tags/" .. entry.tag
    local existing, err = remote_sha(ctx, url, ref)
    if not existing then return "failed", err end
    if existing == entry.commit then return "up-to-date" end
    if existing ~= "" then
      if entry.package == M.UNICODE_PACKAGE then return "kept" end
      return "failed", ("%s already has the tag %s at %s, not %s: a tag is never moved"):format(url, entry.tag, existing, entry.commit)
    end
    local _, ok, perr = git(ctx, ("push %s %s:%s"):format(M.q(url), M.q(entry.commit), M.q(ref)))
    if not ok then return "failed", ("push of %s to %s failed: %s"):format(entry.tag, url, perr) end
    entry.pushed = true
    return "pushed"
  end
  local ref = "refs/heads/main"
  local existing, err = remote_sha(ctx, url, ref)
  if not existing then return "failed", err end
  if existing == entry.commit then return "up-to-date" end
  -- Forced: the parent of the tip (the split) changes with every new split, see the header.
  local _, ok, perr = git(ctx, ("push --force %s %s:%s"):format(M.q(url), M.q(entry.commit), M.q(ref)))
  if not ok then return "failed", ("push of main to %s failed: %s"):format(url, perr) end
  entry.pushed = true
  return "pushed"
end

local function fail(problems, data) return { ok = false, problems = problems, data = data } end

function M.run(ctx)
  local options, perr = M.parse_args(ctx.args or {})
  if not options then return fail({ perr .. "\nusage: split [--package p]... [--ref r] [--push] [--engine=auto|splitsh-lite|subtree] [--org=o] [--remote-base=url]" }) end
  local run_ctx = { root = ctx.root, options = options }
  run_ctx.scratch = util.make_temp_dir(ctx.root .. "/.hecate/tmp", "split")
  if not run_ctx.scratch then return fail({ "cannot create a directory under .hecate/tmp" }) end
  local report = M.execute(run_ctx)
  util.remove_tree(run_ctx.scratch)
  return report
end

---@param ctx table
---@return table report
function M.execute(ctx)
  local options = ctx.options
  local shallow = trim((git(ctx, "rev-parse --is-shallow-repository")))
  if shallow == "true" then
    return fail({ "the repository is shallow: fetch the full history first (git fetch --unshallow, or fetch-depth: 0)" })
  end
  local out, ok, err = git(ctx, ("rev-parse --verify --quiet %s"):format(M.q(options.ref .. "^{commit}")))
  local commit = trim(out)
  if not ok or commit == "" then return fail({ ("cannot resolve --ref '%s' to a commit%s"):format(options.ref, err ~= "" and (": " .. err) or "") }) end

  local engine = options.engine
  if engine == "auto" then engine = command_exists("splitsh-lite") and "splitsh-lite" or "subtree" end
  if engine == "splitsh-lite" and not command_exists("splitsh-lite") then
    return fail({ "splitsh-lite is not installed (use --engine=subtree, the documented fallback with the same SHAs)" })
  end

  local release = options.ref:gsub("^refs/tags/", "")
  local mode = release_version.parse(release) and "tag" or "branch"

  local listing = git(ctx, ("ls-tree -d --name-only %s packages/"):format(M.q(commit)))
  local present, available = {}, {}
  for line in listing:gmatch("[^\r\n]+") do
    local name = line:match("^packages/(.+)$")
    if name then present[name] = true; available[#available + 1] = name end
  end
  table.sort(available)
  local packages = options.packages
  if #packages == 0 then
    packages = available
  else
    for _, name in ipairs(packages) do
      if not present[name] then return fail({ ("packages/%s does not exist at %s"):format(name, options.ref) }) end
    end
  end
  if #packages == 0 then return fail({ "no package under packages/ at " .. options.ref }) end
  local skipped
  packages, skipped = mirrors.partition(packages)

  local files, terr = template_files(ctx, commit)
  if not files then return fail({ terr }) end
  if #files == 0 then return fail({ M.TEMPLATE_DIR .. " is empty or missing at " .. options.ref }) end

  local data = { engine = engine, ref = options.ref, source = commit, mode = mode, packages = {} }
  local problems = {}
  local lines = {}
  for _, name in ipairs(skipped) do lines[#lines + 1] = ("%-16s no mirror (built from the monorepo, ADR 0017)"):format(name) end
  for index, name in ipairs(packages) do
    local entry = { package = name, mirror = M.mirror_name(name), pushed = false, status = "split" }
    data.packages[#data.packages + 1] = entry
    io.stderr:write(("split: package %d of %d: %s (mirror %s)\n"):format(index, #packages, name, entry.mirror))
    local label = name
    local unicode_version
    if mode == "tag" and name == M.UNICODE_PACKAGE then
      local text = git(ctx, ("show %s"):format(M.q(commit .. ":packages/unicode-data/tests/external.lua")))
      local chunk = load(text, "=external.lua", "t", {})
      local ok_pins, pins = pcall(chunk or function() error("unreadable") end)
      if ok_pins and type(pins) == "table" then
        for _, pin in ipairs(pins) do unicode_version = unicode_version or tostring(pin.url or ""):match("/Public/(%d+%.%d+%.%d+)/ucd/") end
      end
      if not unicode_version then problems[#problems + 1] = "no Unicode version in packages/unicode-data/tests/external.lua at " .. options.ref end
    end
    if mode == "tag" and (name ~= M.UNICODE_PACKAGE or unicode_version) then entry.tag = M.tag_name(name, release, unicode_version) end
    if mode == "tag" and not entry.tag then
      entry.status = "failed"
    else
      local tip, serr = split_prefix(ctx, engine, "packages/" .. name, commit)
      if not tip then
        entry.status = "failed"
        problems[#problems + 1] = ("%s: %s"):format(name, serr)
      else
        local result, ierr = inject(ctx, name, tip, files)
        if not result then
          entry.status = "failed"
          problems[#problems + 1] = ("%s: %s"):format(name, ierr)
        else
          entry.split, entry.commit = tip, result
          entry.ref = entry.tag and ("refs/hecate/mirrors/%s/tags/%s"):format(name, entry.tag) or ("refs/hecate/mirrors/%s/heads/main"):format(name)
          local _, updated, uerr = git(ctx, ("update-ref %s %s"):format(M.q(entry.ref), M.q(result)))
          if not updated then problems[#problems + 1] = ("%s: update-ref failed: %s"):format(name, uerr) end
          if options.push then
            local base = options.remote_base or ("https://github.com/" .. options.org)
            entry.url = ("%s/%s.git"):format(base:gsub("/$", ""), entry.mirror)
            local status, message = push(ctx, entry, entry.url)
            entry.status = status
            if message then problems[#problems + 1] = ("%s: %s"):format(name, message) end
          end
        end
      end
    end
    io.stderr:write(("split: %s: %s%s\n"):format(name, entry.status, entry.url and (" (" .. entry.url .. ")") or ""))
    lines[#lines + 1] = ("%-16s %s  %s%s"):format(label, entry.commit or "-", entry.tag and ("tag " .. entry.tag) or "branch main", entry.status ~= "split" and (" (" .. entry.status .. ")") or "")
  end
  local header = ("split %s at %s with %s%s"):format(options.ref, commit:sub(1, 12), engine, engine == "subtree" and " (fallback, same SHAs as splitsh-lite)" or "")
  return { ok = #problems == 0, problems = problems, data = data, output = header .. "\n" .. table.concat(lines, "\n") }
end

return M
