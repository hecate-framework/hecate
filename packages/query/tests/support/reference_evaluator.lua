-- A minimal evaluator for the tests of the package only (not exported): it exists to test the conformance suite of
-- evaluators (ADR 0036). A conforming one passes; each switch of `options` breaks one rule of the contract so that the suite
-- can be shown to fail it. The plan holds the tree, and `execute` interprets it over lists of tuples (an absent attribute is
-- NULL), which also checks the golden cases themselves.
local core = require("hecate.core")
local query = require("hecate.query")
local interface = require("hecate.query.evaluator_interface")

local M = {}

--- The kinds of the small evaluator.
local SMALL = {
  relation = true, attribute = true, parameter = true, constant = true, null = true, comparison = true, conjunction = true,
  disjunction = true, negation = true, is_null = true, selection = true, projection = true,
}

---@class hecate.query.tests.ReferencePlan : hecate.query.Plan
local ReferencePlan = core.value_class("ReferencePlan", query.Plan)
core.finalise(ReferencePlan)

--- Switches that break the contract: `ignore_unknown` (compile accepts a node it does not support), `reorder` (parameters in
--- reverse), `mutate` (writes to the tree), `omit_capability` (a missing key), `invalid_capability` (a value out of range),
--- `skip_check` (no `statement:check()`), `nondeterministic` (a counter in the plan), `supported` (a set of kinds; `nil` is all).
---@class hecate.query.tests.ReferenceOptions
---@field supported? table<string, boolean>

local Reference = core.class("ReferenceEvaluator", nil, { implements = { query.Evaluator } })

---@param options? table
function Reference:init(options)
  self.options = options or {}
  self.supported = self.options.supported
  if self.supported == nil and not self.options.everything then self.supported = SMALL end
  self.counter = 0
end

function Reference:name() return "reference" end

function Reference:capabilities()
  local capabilities = { collation = self.options.collation or "binary", like_case_sensitive = true, integer_overflow = "error" }
  if self.options.omit_capability then capabilities[self.options.omit_capability] = nil end
  if self.options.invalid_capability then capabilities.collation = "locale" end
  return capabilities
end

function Reference:supports(kind)
  if self.supported == nil then return require("hecate.query.node").by_kind[kind] ~= nil end
  return self.supported[kind] == true
end

function Reference:compile(root)
  if not self.options.skip_check then interface.prepare(root) end
  local parameters = {}
  interface.walk_all(root, function(current)
    ---@cast current any
    if not self.options.ignore_unknown and not self:supports(current.kind) then
      error(query.UnsupportedNodeError("reference: the kind " .. current.kind .. " is not supported",
        { context = { kind = current.kind } }))
    end
    if current.kind == "parameter" then parameters[#parameters + 1] = current.value end
  end)
  if self.options.reorder then
    local reversed = {}
    for index = #parameters, 1, -1 do reversed[#reversed + 1] = parameters[index] end
    parameters = reversed
  end
  if self.options.mutate then rawset(root, "marker", true) end
  self.counter = self.counter + 1
  return ReferencePlan({ parameters = parameters, evaluator = self:name(), root = root,
    serial = self.options.nondeterministic and self.counter or 0 })
end
core.finalise(Reference)

-- Execution: three-valued logic over lists ---------------------------------------------------------------------------

local function value_of(expression, row)
  local kind = expression.kind
  if kind == "attribute" then return row[expression.name] end
  if kind == "parameter" or kind == "constant" then return expression.value end
  if kind == "null" then return nil end
  error("the reference evaluator cannot take the value of a " .. kind)
end

local compare = {
  equals = function(a, b) return a == b end,
  not_equals = function(a, b) return a ~= b end,
  less_than = function(a, b) return a < b end,
  less_than_or_equal = function(a, b) return a <= b end,
  greater_than = function(a, b) return a > b end,
  greater_than_or_equal = function(a, b) return a >= b end,
}

local function truth(expression, row)
  local kind = expression.kind
  if kind == "comparison" then
    local left, right = value_of(expression.left, row), value_of(expression.right, row)
    if left == nil or right == nil then return "unknown" end
    return compare[expression.operator](left, right) and "true" or "false"
  elseif kind == "is_null" then
    local isnull = value_of(expression.operand, row) == nil
    if expression.negated then isnull = not isnull end
    return isnull and "true" or "false"
  elseif kind == "negation" then
    local operand = truth(expression.operand, row)
    return operand == "unknown" and "unknown" or (operand == "true" and "false" or "true")
  elseif kind == "conjunction" or kind == "disjunction" then
    local absorbing = kind == "conjunction" and "false" or "true"
    local result = kind == "conjunction" and "true" or "false"
    for _, operand in ipairs(expression.operands) do
      local value = truth(operand, row)
      if value == absorbing then return absorbing end
      if value == "unknown" then result = "unknown" end
    end
    return result
  end
  error("the reference evaluator cannot take the truth of a " .. kind)
end

local function rows_of(tree, sources)
  if tree.kind == "relation" then
    local rows = {}
    for index, row in ipairs(sources[tree.name]) do rows[index] = row end
    return rows
  elseif tree.kind == "selection" then
    local rows = {}
    for _, row in ipairs(rows_of(tree.input, sources)) do
      if truth(tree.predicate, row) == "true" then rows[#rows + 1] = row end
    end
    return rows
  elseif tree.kind == "projection" then
    local rows = {}
    for _, row in ipairs(rows_of(tree.input, sources)) do
      local tuple = {}
      for _, item in ipairs(tree.items) do tuple[item.name] = row[item.name] end
      rows[#rows + 1] = tuple
    end
    return rows
  end
  error("the reference evaluator cannot run a " .. tree.kind)
end

--- Runs a plan over the tuples of `sources` (the `execute` option of the conformance suite).
---@param plan any  a `ReferencePlan`
---@param sources table<string, table[]>
---@return table[]
function M.execute(plan, sources) return rows_of(plan.root, sources) end

M.Evaluator = Reference
M.Plan = ReferencePlan
M.SMALL = SMALL

--- A conforming evaluator over a small set of kinds, or over all of them with `everything`; `options` switches on a defect.
---@param options? table
---@return hecate.query.Evaluator
function M.new(options) return Reference(options) end

return M
