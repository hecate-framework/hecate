-- Reads the SARIF reports of the security tools (automation.md, "Security findings"): what a pull request introduces, and
-- the form of a report that code scanning can show.
local util = require("lib.util")

local M = {}

--- A report, or nil when the text is not the report of a run: a tool that could not run must not look like a clean one.
---@param text string
---@return table? sarif
---@return string? problem
function M.parse(text)
  local sarif, problem = util.decode_json(text)
  if problem then return nil, problem end
  local runs = type(sarif) == "table" and sarif.runs
  if type(runs) ~= "table" or not runs[1] then return nil, "no run" end
  for _, run in ipairs(runs) do
    if type(run.results) ~= "table" then return nil, "a run without results" end
  end
  return sarif
end

-- The crate (or the advisory and crate) of a result. A crate of the workspace is named by its path, which differs between
-- the two checkouts: only the part after `#` is kept.
local function subject(result)
  local prints = result.partialFingerprints or {}
  local name = prints["cargo-deny/krate"] or prints["cargo-audit/advisory-fingerprint"] or ""
  return name:match("#([^#]+)$") or name
end

-- The rule of a result, with the advisory where the rule does not name it (cargo-deny: `a:vulnerability`).
local function rule_of(result)
  local advisory = (result.partialFingerprints or {})["cargo-deny/advisory-id"]
  local rule = result.ruleId or ""
  return advisory and (rule .. " " .. advisory) or rule
end

local function identity(result)
  local name = subject(result)
  return rule_of(result) .. " " .. (name ~= "" and name or result.message.text)
end

local function describe(result)
  local name = subject(result)
  local rule = result.ruleId and rule_of(result) or "?"
  if name == "" or name:find(rule, 1, true) then return rule .. ": " .. result.message.text end
  return ("%s %s: %s"):format(rule, name, result.message.text)
end

-- A warning about the policy itself (a crate present twice, an allowed licence that no crate uses, an ignored advisory that
-- no crate has) is hygiene, not a security finding: it would stay open as an alert for ever.
local function hygiene(result)
  local rule = result.ruleId or ""
  return result.level ~= "error" and (rule:find("^[bl]:") ~= nil or rule == "a:advisory-not-detected")
end

local function errors(sarif)
  local found = {}
  for _, run in ipairs(sarif and sarif.runs or {}) do
    for _, result in ipairs(run.results) do
      if result.level == "error" then found[#found + 1] = result end
    end
  end
  return found
end

--- The errors of `head` that `base` does not have, one line each, without duplicates.
---@param base table? nil when the base has no such report (a new crate)
---@param head table
---@return string[]
function M.introduced(base, head)
  local known, lines = {}, {}
  for _, result in ipairs(errors(base)) do known[identity(result)] = true end
  for _, result in ipairs(errors(head)) do
    local key = identity(result)
    if not known[key] then
      known[key] = true
      lines[#lines + 1] = describe(result)
    end
  end
  return lines
end

--- One report of one run from the reports of a tool on several crates, as code scanning accepts it: each result points at
--- the lockfile of its crate (the tools name absolute paths, some outside the repository), names its crate in the message
--- and has its own line fingerprint (every result is on line 1 of a lockfile).
---@param reports {lockfile: string, sarif: table}[]
---@return table
function M.merge(reports)
  local rules, results, seen = util.array({}), util.array({}), {}
  local driver
  for _, report in ipairs(reports) do
    for _, run in ipairs(report.sarif.runs) do
      driver = driver or run.tool.driver
      for _, rule in ipairs(run.tool.driver.rules or {}) do
        if not seen[rule.id] then
          seen[rule.id] = true
          rules[#rules + 1] = rule
        end
      end
      for _, result in ipairs(run.results) do
        if not hygiene(result) then
          results[#results + 1] = {
            ruleId = result.ruleId,
            level = result.level,
            message = { text = describe(result) },
            locations = util.array({ { physicalLocation = {
              artifactLocation = { uri = report.lockfile }, region = { startLine = 1 },
            } } }),
            partialFingerprints = { primaryLocationLineHash = report.lockfile .. " " .. identity(result) },
          }
        end
      end
    end
  end
  local merged_driver = {}
  for name, value in pairs(driver or {}) do merged_driver[name] = value end
  merged_driver.rules = rules
  return {
    ["$schema"] = "https://json.schemastore.org/sarif-2.1.0.json",
    version = "2.1.0",
    runs = util.array({ { tool = { driver = merged_driver }, results = results } }),
  }
end

--- How many of the open alerts of code scanning are serious: a security severity of `high` or `critical`, or, for a rule
--- that rates none, the severity `error`.
---@param pages any the answer of the API, every page in one list (`gh api --paginate --slurp`)
---@return integer? count nil when the answer is not a list of pages of alerts
function M.serious(pages)
  if type(pages) ~= "table" or #pages == 0 then return nil end
  local count = 0
  for _, page in ipairs(pages) do
    if type(page) ~= "table" or (next(page) ~= nil and #page == 0) then return nil end
    for _, alert in ipairs(page) do
      local rule = type(alert) == "table" and alert.rule
      if type(rule) ~= "table" then return nil end
      local severity = rule.security_severity_level
      if severity == "high" or severity == "critical" or (type(severity) ~= "string" and rule.severity == "error") then
        count = count + 1
      end
    end
  end
  return count
end

--- The text of a report.
---@param sarif table
---@return string
function M.encode(sarif)
  return util.json(sarif) .. "\n"
end

return M
