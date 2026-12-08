-- Stages: which test files may run at the same time and which must run one at a time (fixed ports, shared files, a
-- database). A stage is `{ match = <Lua pattern or list of patterns>, jobs = <workers at once> }`. A file belongs to the
-- first stage whose pattern matches its path; a stage without `match` (it must be the last) takes what is left; a file that
-- no stage takes runs in a stage of its own, one at a time, after the others: the safe default for a file nobody described.
-- Stages run in order, and a stage ends before the next one starts. Decision: OQ-165 (option A).
global <const> require, type, ipairs, pairs, pcall, error, table, math, tostring, string

local core = require("hecate.core")

--- A stage of a test run.
---@class hecate.test.Stage
---@field match? string|string[]  Lua pattern(s) on the path of a file (default: the files no earlier stage took)
---@field jobs? integer  files run at once in this stage (default: the `jobs` option, else 1)

--- The shape `run_parallel` takes: how many files each stage holds, and its concurrency.
---@class hecate.test.StagePlan
---@field size integer
---@field jobs integer

---@class hecate.test.stages
local M = {}

local KEYS = { match = true, jobs = true }

local function refuse(message) error(core.ArgumentError("test.stages: " .. message), 3) end

local function check_jobs(value, where)
  if math.type(value) ~= "integer" or value < 1 then refuse(where .. " must be a whole number of at least 1") end
end

--- Checks a list of stages. Raises `hecate.core.ArgumentError` naming what is wrong.
---@param spec any
function M.validate(spec)
  if type(spec) ~= "table" then refuse("stages must be a list of stages") end
  local rest
  for index, stage in ipairs(spec) do
    if type(stage) ~= "table" then refuse(("stage %d must be a table"):format(index)) end
    for key in pairs(stage) do
      if not KEYS[key] then refuse(("stage %d has an unknown key '%s' (match, jobs)"):format(index, tostring(key))) end
    end
    if stage.jobs ~= nil then check_jobs(stage.jobs, ("jobs of stage %d"):format(index)) end
    if stage.match == nil then
      if rest then refuse(("only one stage may have no match (stages %d and %d)"):format(rest, index)) end
      rest = index
    else
      local patterns = type(stage.match) == "table" and stage.match or { stage.match }
      if #patterns == 0 then refuse(("match of stage %d is an empty list"):format(index)) end
      for _, pattern in ipairs(patterns) do
        if type(pattern) ~= "string" then refuse(("match of stage %d must be a pattern or a list of patterns"):format(index)) end
        if not pcall(string.find, "", pattern) then refuse(("'%s' (match of stage %d) is not a valid Lua pattern"):format(pattern, index)) end
      end
    end
  end
  if rest and rest ~= #spec then refuse(("the stage without match (stage %d) must be the last"):format(rest)) end
end

local function matches(stage, path)
  if stage.match == nil then return true end
  local patterns = type(stage.match) == "table" and stage.match or { stage.match }
  for _, pattern in ipairs(patterns) do
    if path:find(pattern) then return true end
  end
  return false
end

--- Arranges `files` stage by stage. Returns the files in the order they run (each stage keeps the order of `files`) and the
--- plan for `run_parallel` (`size` files, `jobs` at once, per stage); a stage that takes no file is left out.
---
--- `options.jobs` is the number of files to run at once where a stage allows concurrency: it replaces the `jobs` of a stage
--- that has more than one (and is the `jobs` of a stage that has none); a stage with `jobs = 1` stays serial.
---
--- Raises `hecate.core.ArgumentError` for a bad list of stages or a bad `jobs`.
---@param files string[]
---@param spec? hecate.test.Stage[]
---@param options? { jobs?: integer }
---@return string[] ordered
---@return hecate.test.StagePlan[] plan
function M.arrange(files, spec, options)
  spec = spec or {}
  M.validate(spec)
  local override = options and options.jobs
  if override ~= nil then check_jobs(override, "jobs") end
  local function jobs_of(stage)
    if stage.jobs == nil then return override or 1 end
    if stage.jobs > 1 and override then return override end
    return stage.jobs
  end

  local taken, groups = {}, {}
  for index, stage in ipairs(spec) do
    groups[index] = {}
    for position, path in ipairs(files) do
      if not taken[position] and matches(stage, path) then
        taken[position] = true
        groups[index][#groups[index] + 1] = path
      end
    end
  end
  -- what no stage took: one at a time, after the others, unless a stage with no match took it above
  local left = {}
  for position, path in ipairs(files) do
    if not taken[position] then left[#left + 1] = path end
  end

  local ordered, plan = {}, {}
  for index, stage in ipairs(spec) do
    if #groups[index] > 0 then
      for _, path in ipairs(groups[index]) do ordered[#ordered + 1] = path end
      plan[#plan + 1] = { size = #groups[index], jobs = jobs_of(stage) }
    end
  end
  if #left > 0 then
    for _, path in ipairs(left) do ordered[#ordered + 1] = path end
    -- with no stage at all, the files are one stage that takes the `jobs` option; otherwise the rest is serial
    plan[#plan + 1] = { size = #left, jobs = #spec == 0 and (override or 1) or 1 }
  end
  return ordered, plan
end

return M
