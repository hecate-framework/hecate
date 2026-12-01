-- release verify [--skip-gates]: what must hold before a release is tagged (`release.yml` rehearses the build, this
-- checks the repository). It runs the static gates that decide whether the tree is releasable, then checks the
-- changelog: the section of the version in `VERSION` exists and states its Lua line, and `[Unreleased]` is empty.
-- `Proposed` ADRs are listed (`data.proposed`), they do not fail the task: promoting an ADR is an owner gate.
-- `release prepare`, `rocks`, `binaries`, `sbom`, `sign` and `packages` are specified in automation.md and still to do.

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

M.description = "release verify: the static gates, the changelog section of VERSION and the Proposed ADRs (no publishing)"

---@param ctx { root: string, args: string[], gates?: table<string, fun(ctx: table): table> }
---@return table
function M.run(ctx)
  local sub = ctx.args[1]
  if sub ~= "verify" then
    return { ok = false, problems = { "usage: release verify [--skip-gates]  (prepare, rocks, binaries, sbom, sign and packages are not implemented yet)" } }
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
  local proposed = M.proposed(read(ctx.root .. "/docs/adr/README.md") or "")
  return { ok = #problems == 0, problems = problems, data = { version = version, proposed = proposed } }
end

return M
