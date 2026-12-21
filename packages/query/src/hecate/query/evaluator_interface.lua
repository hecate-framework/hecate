-- The contract between an expression tree and what runs it (ADR 0036): the `Evaluator` interface, the capability keys
-- that every evaluator reports, and the helpers an implementation shares (`prepare`, `walk_all`).
global <const> require, type, ipairs, pairs, error, tostring

local core = require("hecate.core")
local errors = require("hecate.query.errors")
local node = require("hecate.query.node")

--- What an evaluator turns a tree into and how it refuses a tree it cannot handle (ADR 0036).
---
--- - `name()` is a stable name (`"postgresql"`, `"lists"`).
--- - `capabilities()` is a table with **every** key of `hecate.query.required_capabilities` and a documented value: what the
---   evaluator chose where the reference semantics (`data-access.md`) leave the choice open.
--- - `supports(kind)` says whether the evaluator handles a node kind (the node-kind table of the package README), so that a
---   caller can choose or refuse early; it never raises for an unknown kind, it answers `false`.
--- - `compile(root, options)` walks the tree once, from any query, statement or definition node, and returns a
---   `hecate.query.Plan`. A node it cannot handle raises `hecate.query.UnsupportedNodeError` with `context.kind`; it never
---   silently ignores a node. It calls `statement:check()` on a statement before compiling it (an incomplete statement
---   raises the check error). `prepare` does both preliminary steps. The complexity of `compile` is stated in the size of
---   the tree (ADR 0035).
---
--- - `plan.parameters` are the bound values in the order in which the evaluator binds them, which it documents: every
---   `parameter` node of the tree is bound exactly once. A positional (`?`) dialect builds them in the order of its text and
---   maps each `parameter` node to its position; `walk_all` gives the order of the tree.
---
--- A class declares it with `core.class(name, nil, { implements = { query.Evaluator } })`, and the conformance suite
--- `hecate.query.evaluator_conformance` runs against any implementation.
---@class hecate.query.Evaluator
---@field name fun(self: hecate.query.Evaluator): string
---@field capabilities fun(self: hecate.query.Evaluator): table<string, any>
---@field supports fun(self: hecate.query.Evaluator, kind: string): boolean
---@field compile fun(self: hecate.query.Evaluator, root: hecate.query.Node, options?: table): hecate.query.Plan
local Evaluator = core.interface("Evaluator", { "name", "capabilities", "supports", "compile" })

--- An immutable, ordered list of values (a `hecate.query.NodeList`).
---@class hecate.query.CapabilityValues
---@field collation hecate.query.NodeList  `"binary"` (byte order, never the locale) or `"database"` (the database decides)
---@field like_case_sensitive hecate.query.NodeList  `true`, `false` or `"database"`
---@field integer_overflow hecate.query.NodeList  `"error"`, `"wrap"` or `"database"`
---@overload fun(values: table): hecate.query.CapabilityValues
local CapabilityValues = core.value_class("CapabilityValues")
---@param values table<string, any[]>
function CapabilityValues:init(values)
  for key, list in pairs(values) do self[key] = node.NodeList(list) end
end
core.finalise(CapabilityValues)

--- The keys that `capabilities()` must have, in the order they are documented.
---@type hecate.query.NodeList
local required_capabilities = node.NodeList({ "collation", "like_case_sensitive", "integer_overflow" })

--- The valid values of each required key.
---@type hecate.query.CapabilityValues
local capability_values = CapabilityValues({
  collation = { "binary", "database" },
  like_case_sensitive = { true, false, "database" },
  integer_overflow = { "error", "wrap", "database" },
})

--- Checks a table returned by `capabilities()`: every required key is present and has a valid value. Public API, for the
--- evaluators and their tests (`hecate.query.evaluator_interface.check_capabilities`).
---@param capabilities any
---@return boolean ok
---@return string? problem  what is wrong, when `ok` is false
local function check_capabilities(capabilities)
  if type(capabilities) ~= "table" then return false, "capabilities() must return a table, got " .. type(capabilities) end
  for _, key in ipairs(required_capabilities --[[@as string[] ]]) do
    local value = capabilities[key]
    if value == nil then return false, ("capabilities() omits the required key %s"):format(key) end
    local valid = false
    for _, candidate in ipairs(capability_values[key] --[[@as any[] ]]) do
      if candidate == value then valid = true end
    end
    if not valid then
      return false, ("capabilities().%s has the invalid value %s"):format(key, tostring(value))
    end
  end
  return true
end

--- The preliminary steps of every `compile`: the root must be a node, and a statement is checked (`statement:check()`)
--- before anything else, so that an incomplete statement raises `InvalidExpressionError` `incomplete_statement`.
--- Returns `root`. Public API, for the evaluators (`hecate.query.evaluator_interface.prepare`): call it first in `compile`.
---@param root hecate.query.Node
---@return hecate.query.Node root
local function prepare(root)
  if not node.is_node(root) then
    error(errors.InvalidExpressionError(
      ("query.Evaluator.compile: the root must be a node of an expression tree, got %s"):format(type(root)),
      { context = { reason = "invalid_operand", operation = "query.Evaluator.compile" } }), 2)
  end
  if root.is_statement then (root --[[@as hecate.query.Statement]]):check() end
  return root
end

--- Calls `visit(node)` for `root` and every node under it, depth first, left to right, in the order of `children()`: the
--- order in which bound parameters are numbered. Unlike `hecate.query.node.walk` it also enters sub-queries, because their
--- parameters belong to the statement that holds them, and a node shared by two parents is visited once for each (the number of
--- visits is the `weight` of the root, at most 1,000,000). It uses a stack, not recursion. Public API, for the evaluators
--- (`hecate.query.evaluator_interface.walk_all`).
---@param root hecate.query.Node
---@param visit fun(node: hecate.query.Node)
local function walk_all(root, visit)
  local stack, top = { root }, 1
  while top > 0 do
    local current = stack[top]
    stack[top] = nil
    top = top - 1
    visit(current)
    local children = current:children()
    for index = #children, 1, -1 do
      top = top + 1
      stack[top] = children[index]
    end
  end
end

return {
  Evaluator = Evaluator,
  required_capabilities = required_capabilities,
  capability_values = capability_values,
  check_capabilities = check_capabilities,
  prepare = prepare,
  walk_all = walk_all,
}
