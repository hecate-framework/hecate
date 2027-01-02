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
--- - `supports(kind, feature)` says whether the evaluator handles a named optional feature of a kind (`query.features`: a `full`
---   join, the `all` variant of a set operator, a `returning`, ...). It answers `false` for an unknown kind or feature and for a
---   feature of a kind that `supports(kind)` refuses; `supports(kind)` alone says nothing about the features: an evaluator that
---   refuses one feature of a kind answers `supports(kind)` true and `supports(kind, feature)` false for it.
--- - `compile(root, options)` walks the tree once, from any query, statement or definition node, and returns a
---   `hecate.query.Plan`. A node it cannot handle raises `hecate.query.UnsupportedNodeError` with `context.kind`, and, when
---   it handles the kind but refuses a feature of it, also `context.feature`; it never silently ignores a node or a feature. It calls `statement:check()` on a statement before compiling it (an incomplete statement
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
--- A stable name (`"postgresql"`, `"lists"`). The bound is that of the evaluators of `hecate.sql`; another implementation states its own.
--- Complexity: time O(1), space O(1)
---@field name fun(self: hecate.query.Evaluator): string
--- The value of every required capability key. The bound is that of the evaluators of `hecate.sql`; another implementation states its own.
--- Complexity: time O(1), space O(1)
---@field capabilities fun(self: hecate.query.Evaluator): table<string, any>
--- Whether the evaluator handles a node kind, or a feature of it. The bound is that of the evaluators of `hecate.sql`; another implementation states its own.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@field supports fun(self: hecate.query.Evaluator, kind: string, feature?: string): boolean
--- Compiles a tree into a plan. The bound is that of the evaluators of `hecate.sql`; another implementation states its own.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@field compile fun(self: hecate.query.Evaluator, root: hecate.query.Node, options?: table): hecate.query.Plan
local Evaluator = core.interface("Evaluator", { "name", "capabilities", "supports", "compile" })

--- An immutable, ordered list of values (a `hecate.query.NodeList`).
---@class hecate.query.CapabilityValues
---@field collation hecate.query.NodeList  `"binary"` (byte order, never the locale) or `"database"` (the database decides)
---@field like_case_sensitive hecate.query.NodeList  `true`, `false` or `"database"`
---@field integer_overflow hecate.query.NodeList  `"error"`, `"wrap"` or `"database"`
---@overload fun(values: table): hecate.query.CapabilityValues
local CapabilityValues = core.value_class("CapabilityValues")
--- Copies each list of `values` into an immutable `NodeList`.
--- Complexity: time O(n), space O(n)
--- n number of values in all the lists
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

--- The optional features of node kinds that an evaluator may refuse while it handles the kind: `features[kind]` is the list of
--- the feature names of the kind (the node-kind table of the package README). `used_features` says which a node uses.
---@type hecate.query.CapabilityValues
local features = CapabilityValues({
  join = { "inner", "left", "right", "full", "cross" },  -- the `join_type` of the node
  union = { "all" },  -- `all = true`: UNION ALL
  intersection = { "all" },  -- INTERSECT ALL
  difference = { "all" },  -- EXCEPT ALL
  insert = { "default", "returning" },  -- a `default` in a tuple of `values`; a `returning`
  update = { "returning" },
  delete = { "returning" },
  drop_relation = { "if_exists" },
  drop_index = { "if_exists" },
  alter_attribute = { "type", "not_null" },  -- a change of type; a change of nullability
})

--- The features, listed in `features`, that `current` itself uses (its own fields, not those of its children), as a list of
--- names in the order of `features[current.kind]`. `join` uses the feature named by its `join_type`; an `insert` uses `default`
--- when a tuple of its `values` holds a `default` node. A kind without a feature gives an empty list. Public API, for the
--- evaluators that refuse a feature (`hecate.query.evaluator_interface.used_features`).
--- Complexity: time O(n), space O(1)
--- n number of items in the tuples of an insert (1 for any other node)
---@param current hecate.query.Node
---@return string[] used
local function used_features(current)
  ---@cast current any
  local kind, used = current.kind, {}
  if kind == "join" then
    used[1] = current.join_type
  elseif kind == "union" or kind == "intersection" or kind == "difference" then
    if current.all then used[1] = "all" end
  elseif kind == "insert" then
    local has_default = false
    for _, tuple in ipairs(current.tuples or {}) do
      for _, item in ipairs(tuple.items) do
        if item.kind == "default" then has_default = true end
      end
    end
    if has_default then used[#used + 1] = "default" end
    if current.returning_items ~= nil then used[#used + 1] = "returning" end
  elseif kind == "update" or kind == "delete" then
    if current.returning_items ~= nil then used[1] = "returning" end
  elseif kind == "alter_attribute" then
    if current.type ~= nil then used[#used + 1] = "type" end
    if current.not_null ~= nil then used[#used + 1] = "not_null" end
  elseif kind == "drop_relation" or kind == "drop_index" then
    if current.if_exists then used[1] = "if_exists" end
  end
  return used
end

--- Checks a table returned by `capabilities()`: every required key is present and has a valid value. Public API, for the
--- evaluators and their tests (`hecate.query.evaluator_interface.check_capabilities`).
--- Complexity: time O(1), space O(1)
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
--- Complexity: time O(1), space O(1)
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
--- Complexity: time O(n), space O(n)
--- n number of nodes under `root`, a shared node counted at each use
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
  features = features,
  used_features = used_features,
  check_capabilities = check_capabilities,
  prepare = prepare,
  walk_all = walk_all,
}
