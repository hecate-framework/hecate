-- Affected-package computation (pure functions).
local M = {}

-- The package whose CI run also runs the examples (ci.yml).
local EXAMPLES_PACKAGE <const> = "kernel"
-- The package that builds the documentation sites of the examples (`examples/<name>/docs/`, tested by
-- `examples/<name>/tests/docs_build_test.lua`): its run builds the native module, which the test needs.
local EXAMPLES_DOCS_PACKAGE <const> = "doc"

--- Builds the set of packages affected by changed files, following reverse dependencies.
---@param files string[]  repository-relative changed paths
---@param deps table<string, string[]>  package -> direct dependencies
---@return string[] sorted affected package names
function M.compute(files, deps)
  local affected, all = {}, false
  for _, file in ipairs(files) do
    local pkg = file:match("^packages/([^/]+)/")
    if pkg then
      if deps[pkg] then affected[pkg] = true end
    elseif file:match("^examples/[^/]+/docs/") then
      -- The site of an example, Markdown included: its build is a test, run with `doc` (ci.yml).
      if deps[EXAMPLES_DOCS_PACKAGE] then affected[EXAMPLES_DOCS_PACKAGE] = true end
    elseif file:match("^examples/[^/]+/") and not file:match("%.md$") then
      -- The examples are applications of the kernel: CI runs them in the run of `kernel` (ci.yml), so a change
      -- to an example affects `kernel`, and the example is tested on the three platforms.
      if deps[EXAMPLES_PACKAGE] then affected[EXAMPLES_PACKAGE] = true end
    elseif not (file:match("^docs/") or file:match("%.md$") or file:match("^website/")
        or file:match("^%.claude/") or file:match("^examples/")) then
      all = true
    end
  end
  local reverse = {}
  for name, list in pairs(deps) do
    for _, d in ipairs(list) do
      reverse[d] = reverse[d] or {}
      table.insert(reverse[d], name)
    end
  end
  local queue = {}
  for name in pairs(all and deps or affected) do
    affected[name] = true
    queue[#queue + 1] = name
  end
  while #queue > 0 do
    local n = table.remove(queue)
    for _, r in ipairs(reverse[n] or {}) do
      if not affected[r] then
        affected[r] = true
        queue[#queue + 1] = r
      end
    end
  end
  local out = {}
  for name in pairs(affected) do out[#out + 1] = name end
  table.sort(out)
  return out
end

--- Tells whether any of the given packages is `target` or depends on it, directly or not: whether a run that covers
--- these packages needs what `target` builds (for example the native modules of `json`).
---@param names string[]
---@param target string
---@param deps table<string, string[]>  package -> direct dependencies
---@return boolean
function M.needs(names, target, deps)
  local memo = {}
  local function reaches(name, trail)
    if name == target then return true end
    if memo[name] ~= nil then return memo[name] end
    if trail[name] then return false end -- a cycle is reported by check-boundaries, not here
    trail[name] = true
    local found = false
    for _, dependency in ipairs(deps[name] or {}) do
      if reaches(dependency, trail) then found = true break end
    end
    trail[name] = nil
    memo[name] = found
    return found
  end
  for _, name in ipairs(names) do
    if reaches(name, {}) then return true end
  end
  return false
end

--- A copy of the graph with extra edges: packages that a package runs without depending on it in its rockspec (the
--- end-to-end tests of `cli` install and run the framework in a project). Edges to a package absent from the graph are
--- dropped. The traversal of `needs` stays the same depth-first walk.
---@param deps table<string, string[]>
---@param edges table<string, string[]>  package -> packages it runs
---@return table<string, string[]>
function M.with_edges(deps, edges)
  local out = {}
  for name, list in pairs(deps) do out[name] = { table.unpack(list) } end
  for name, extra in pairs(edges) do
    if out[name] then
      for _, other in ipairs(extra) do
        if out[other] then out[name][#out[name] + 1] = other end
      end
    end
  end
  return out
end

return M
