-- The settings of a read-only mirror repository (ADR 0017) and the comparison with what GitHub reports. Pure functions:
-- `mirrors ensure` applies the plan, `check-mirrors` reports it, both through an injected API (tools/tasks/mirrors.lua).
local M = {}

M.ORG = "hecate-framework"
M.HOMEPAGE = "https://github.com/hecate-framework/hecate"
M.BASE_TOPICS = { "hecate", "lua", "read-only-mirror" }

--- Packages that have no mirror: the meta-rock `hecate` is built from the monorepo itself (ADR 0017), so there is no
--- `hecate-hecate` repository. `split`, `mirrors ensure` and `check-mirrors` all go through this one rule.
M.UNMIRRORED = { hecate = true }

---@param package string
---@return boolean
function M.is_mirrored(package) return not M.UNMIRRORED[package] end

--- Splits a list of package names into those that have a mirror and those that have none (order kept).
---@param packages string[]
---@return string[] mirrored
---@return string[] skipped
function M.partition(packages)
  local mirrored, skipped = {}, {}
  for _, p in ipairs(packages) do
    local into = M.is_mirrored(p) and mirrored or skipped
    into[#into + 1] = p
  end
  return mirrored, skipped
end

--- The one-line description of a package: the quotation line of its README, else a generic sentence.
---@param readme string?
---@param package string
---@return string
function M.description(readme, package)
  local line = (readme or ""):match("\n>%s*([^\n]+)")
  line = line and line:gsub("%s+$", "")
  if line and line ~= "" then return line .. " Read-only mirror of the Hecate monorepo." end
  return ("Hecate %s package. Read-only mirror of the Hecate monorepo."):format(package)
end

--- The settings a mirror must have.
---@param package string
---@param readme string?
---@return table settings   { description, homepage, has_issues, has_wiki, has_projects, has_discussions, archived, topics }
function M.desired(package, readme)
  local topics = {}
  for _, t in ipairs(M.BASE_TOPICS) do topics[#topics + 1] = t end
  topics[#topics + 1] = "hecate-" .. package
  table.sort(topics)
  return {
    description = M.description(readme, package),
    homepage = M.HOMEPAGE,
    has_issues = false, has_wiki = false, has_projects = false, has_discussions = false,
    archived = false,
    topics = topics,
  }
end

M.TAP = "homebrew-hecate"

--- The settings of the Homebrew tap repository (ADR 0017): not a mirror, written by the release pipeline. Issues stay
--- on (formula problems are reported there); the wiki, projects and discussions are off.
---@return table settings   same shape as `desired`
function M.tap_desired()
  return {
    description = "Homebrew tap of Hecate. The formulae are written by the release pipeline of the Hecate monorepo.",
    homepage = M.HOMEPAGE,
    has_issues = true, has_wiki = false, has_projects = false, has_discussions = false,
    archived = false,
    topics = { "hecate", "homebrew", "homebrew-tap", "lua" },
  }
end

M.SCALARS = { "description", "homepage", "has_issues", "has_wiki", "has_projects", "has_discussions", "archived" }

--- The settings that differ: a list of problem texts and the names of the scalar keys to patch.
---@param desired table
---@param actual table   the same shape, as read from the API
---@return string[] problems
---@return string[] keys   scalar keys to patch (topics are reported with the problems and set separately)
---@return boolean topics_differ
function M.diff(desired, actual)
  local problems, keys = {}, {}
  for _, k in ipairs(M.SCALARS) do
    if desired[k] ~= actual[k] then
      problems[#problems + 1] = ("%s is %s, expected %s"):format(k, tostring(actual[k]), tostring(desired[k]))
      keys[#keys + 1] = k
    end
  end
  local have = {}
  for _, t in ipairs(actual.topics or {}) do have[#have + 1] = t end
  table.sort(have)
  local differ = table.concat(have, ",") ~= table.concat(desired.topics, ",")
  if differ then
    problems[#problems + 1] = ("topics are [%s], expected [%s]"):format(table.concat(have, ","), table.concat(desired.topics, ","))
  end
  return problems, keys, differ
end

return M
