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
local SEMANTICS <const> = { like = true, order_key = true, ordering = true }

---@class hecate.query.tests.ReferencePlan : hecate.query.Plan
local ReferencePlan = core.value_class("ReferencePlan", query.Plan)
core.finalise(ReferencePlan)

--- Switches that break the contract: `ignore_unknown` (compile accepts a node it does not support), `reorder` (parameters in
--- reverse), `mutate` (writes to the tree), `omit_capability` (a missing key), `invalid_capability` (a value out of range),
--- `skip_check` (no `statement:check()`), `nondeterministic` (a counter in the plan), `supported` (a set of kinds; `nil` is all),
--- `duplicate_parameter` (the last bound value twice), `plain_error` (a plain error, not `UnsupportedNodeError`), `plain_plan`
--- (a table, not a `Plan`), `wrong_evaluator_name` (`plan.evaluator` is not `name()`), `supports_unknown` (`supports` says yes
--- to a kind that does not exist), `supports_number` (`supports` answers `1`, not `true`), `accept_nil` (a root that is not a
--- node is compiled), `wrong_missing` (an incomplete statement is refused with another `context.missing`),
--- `generic_check_error` (an incomplete statement is refused with a plain error), `iterate_with_pairs` (the plan holds a
--- digest that depends on the addresses of the nodes: equal for one tree, different for two trees built apart), and
--- `like_ignores_escape` (the executed `like` takes the escape character as an ordinary one).
--- `drop_parameter` (the last bound value is left out), `replace_parameter` (the last bound value is replaced by another, the
--- count is right). `reorder` is not a defect for a suite that does not ask for the order of the walk: it binds in reverse,
--- which an evaluator may do when it documents it.
--- `refuse_features` (a set of `"kind.feature"`, such as `"join.full"`, the evaluator refuses them: a conforming way to refuse
--- in part), and the defects `ignore_features` (compile accepts a feature it does not support), `feature_without_context` (the
--- refusal of a feature has no `context.feature`), `supports_unknown_feature` and `supports_feature_of_refused_kind`.
--- `semantics` adds the kinds `like`, `order_key` and `ordering` to the small evaluator, and runs them.
---@class hecate.query.tests.ReferenceOptions
---@field supported? table<string, boolean>

local Reference = core.class("ReferenceEvaluator", nil, { implements = { query.Evaluator } })

---@param options? table
function Reference:init(options)
  self.options = options or {}
  self.supported = self.options.supported
  if self.supported == nil and not self.options.everything then
    self.supported = SMALL
    if self.options.semantics then
      self.supported = {}
      for kind in pairs(SMALL) do self.supported[kind] = true end
      for kind in pairs(SEMANTICS) do self.supported[kind] = true end
    end
  end
  self.counter = 0
end

function Reference:name() return "reference" end

function Reference:capabilities()
  local capabilities = { collation = self.options.collation or "binary", like_case_sensitive = true, integer_overflow = "error" }
  if self.options.omit_capability then capabilities[self.options.omit_capability] = nil end
  if self.options.invalid_capability then capabilities.collation = "locale" end
  return capabilities
end

--- Whether the feature belongs to the kind, per `query.features`.
local function known_feature(kind, feature)
  for _, name in ipairs(interface.features[kind] or {}) do
    if name == feature then return true end
  end
  return false
end

function Reference:supports(kind, feature)
  if feature ~= nil then
    if self.options.supports_unknown_feature and feature == "no_such_feature" then return true end
    if not known_feature(kind, feature) then return false end
    if self.options.supports_feature_of_refused_kind then return true end
    if not self:supports(kind) then return false end
    return not (self.options.refuse_features or {})[kind .. "." .. feature]
  end
  if self.options.supports_unknown and kind == "no_such_kind" then return true end
  local answer
  if self.supported == nil then
    answer = require("hecate.query.node").by_kind[kind] ~= nil
  else
    answer = self.supported[kind] == true
  end
  if self.options.supports_number and answer then return 1 end
  return answer
end

function Reference:compile(root)
  if root == nil and self.options.accept_nil then return ReferencePlan({ parameters = {}, evaluator = self:name() }) end
  if not self.options.skip_check then
    if self.options.wrong_missing or self.options.generic_check_error then
      local ok, err = pcall(interface.prepare, root)
      if not ok then
        if self.options.generic_check_error then error("the statement is not complete") end
        error(query.InvalidExpressionError("reference: incomplete",
          { context = { reason = "incomplete_statement", operation = "reference", missing = "nothing" } }))
      end
    else
      interface.prepare(root)
    end
  end
  local parameters = {}
  local nodes = {}
  interface.walk_all(root, function(current)
    ---@cast current any
    if not self.options.ignore_unknown and not self:supports(current.kind) then
      if self.options.plain_error then error("reference: unsupported kind") end
      error(query.UnsupportedNodeError("reference: the kind " .. current.kind .. " is not supported",
        { context = { kind = current.kind } }))
    end
    if not self.options.ignore_features then
      for _, feature in ipairs(interface.used_features(current)) do
        if not self:supports(current.kind, feature) then
          local context = { kind = current.kind, feature = feature }
          if self.options.feature_without_context then context = { kind = current.kind } end
          error(query.UnsupportedNodeError("reference: the feature " .. feature .. " of " .. current.kind .. " is not supported",
            { context = context }))
        end
      end
    end
    nodes[current] = true
    if current.kind == "parameter" then parameters[#parameters + 1] = current.value end
  end)
  local digest = ""
  if self.options.iterate_with_pairs then
    -- the order of `pairs` over a table keyed by tables follows their addresses: not a function of the tree
    local kinds = {}
    for current in pairs(nodes) do kinds[#kinds + 1] = current.kind end
    digest = table.concat(kinds, ",")
  end
  if self.options.duplicate_parameter and #parameters > 0 then parameters[#parameters + 1] = parameters[#parameters] end
  if self.options.drop_parameter and #parameters > 0 then parameters[#parameters] = nil end
  if self.options.replace_parameter and #parameters > 0 then parameters[#parameters] = "\0replaced" end
  if self.options.reorder then
    local reversed = {}
    for index = #parameters, 1, -1 do reversed[#reversed + 1] = parameters[index] end
    parameters = reversed
  end
  if self.options.mutate then rawset(root, "marker", true) end
  self.counter = self.counter + 1
  if self.options.plain_plan then return { parameters = parameters, evaluator = self:name() } end
  return ReferencePlan({ parameters = parameters, evaluator = self.options.wrong_evaluator_name and "other" or self:name(), root = root,
    serial = self.options.nondeterministic and self.counter or 0, digest = digest, options = self.options })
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

--- Whether `text` matches the LIKE `pattern`: `%` is any sequence (also empty), `_` one character, `escape` makes the next
--- character literal; case sensitive, by bytes. `ignores_escape` is the defect: the escape is an ordinary character.
local function matches(text, pattern, escape, ignores_escape)
  local function match(t, p)
    if p > #pattern then return t > #text end
    local char = pattern:sub(p, p)
    if char == escape and not ignores_escape and p < #pattern then
      return text:sub(t, t) == pattern:sub(p + 1, p + 1) and match(t + 1, p + 2)
    end
    if char == "%" then
      for from = t, #text + 1 do
        if match(from, p + 1) then return true end
      end
      return false
    end
    if t > #text then return false end
    if char == "_" or char == text:sub(t, t) then return match(t + 1, p + 1) end
    return false
  end
  return match(1, 1)
end

local function truth(expression, row, options)
  local kind = expression.kind
  if kind == "like" then
    local text, pattern = value_of(expression.operand, row), value_of(expression.pattern, row)
    if text == nil or pattern == nil then return "unknown" end
    return matches(text, pattern, expression.escape, options.like_ignores_escape) and "true" or "false"
  elseif kind == "comparison" then
    local left, right = value_of(expression.left, row), value_of(expression.right, row)
    if left == nil or right == nil then return "unknown" end
    return compare[expression.operator](left, right) and "true" or "false"
  elseif kind == "is_null" then
    local isnull = value_of(expression.operand, row) == nil
    if expression.negated then isnull = not isnull end
    return isnull and "true" or "false"
  elseif kind == "negation" then
    local operand = truth(expression.operand, row, options)
    return operand == "unknown" and "unknown" or (operand == "true" and "false" or "true")
  elseif kind == "conjunction" or kind == "disjunction" then
    local absorbing = kind == "conjunction" and "false" or "true"
    local result = kind == "conjunction" and "true" or "false"
    for _, operand in ipairs(expression.operands) do
      local value = truth(operand, row, options)
      if value == absorbing then return absorbing end
      if value == "unknown" then result = "unknown" end
    end
    return result
  end
  error("the reference evaluator cannot take the truth of a " .. kind)
end

local function rows_of(tree, sources, options)
  if tree.kind == "relation" then
    local rows = {}
    for index, row in ipairs(sources[tree.name]) do rows[index] = row end
    return rows
  elseif tree.kind == "selection" then
    local rows = {}
    for _, row in ipairs(rows_of(tree.input, sources, options)) do
      if truth(tree.predicate, row, options) == "true" then rows[#rows + 1] = row end
    end
    return rows
  elseif tree.kind == "projection" then
    local rows = {}
    for _, row in ipairs(rows_of(tree.input, sources, options)) do
      local tuple = {}
      for _, item in ipairs(tree.items) do tuple[item.name] = row[item.name] end
      rows[#rows + 1] = tuple
    end
    return rows
  elseif tree.kind == "ordering" then
    local rows = rows_of(tree.input, sources, options)
    -- a stable insertion sort by the keys in order: binary collation (Lua compares strings by bytes in the C locale)
    local function before(a, b)
      for _, key in ipairs(tree.keys) do
        local left, right = value_of(key.operand, a), value_of(key.operand, b)
        if left ~= right then
          local descending = key.direction == "descending"
          if left == nil or right == nil then
            local nulls_first = key.nulls == "first" or (key.nulls == nil and not descending)
            return (left == nil) == nulls_first
          end
          if descending then return left > right end
          return left < right
        end
      end
      return false
    end
    for index = 2, #rows do
      local row, position = rows[index], index - 1
      while position >= 1 and before(row, rows[position]) do
        rows[position + 1] = rows[position]
        position = position - 1
      end
      rows[position + 1] = row
    end
    return rows
  end
  error("the reference evaluator cannot run a " .. tree.kind)
end

--- Runs a plan over the tuples of `sources` (the `execute` option of the conformance suite).
---@param plan any  a `ReferencePlan`
---@param sources table<string, table[]>
---@return table[]
function M.execute(plan, sources) return rows_of(plan.root, sources, plan.options or {}) end

M.Evaluator = Reference
M.Plan = ReferencePlan
M.SMALL = SMALL

--- A conforming evaluator over a small set of kinds, or over all of them with `everything`; `options` switches on a defect.
---@param options? table
---@return hecate.query.Evaluator
function M.new(options) return Reference(options) end

return M
