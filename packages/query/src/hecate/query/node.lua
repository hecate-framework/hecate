-- The base of every node of an expression tree: an immutable value with a `kind`, an ordered list of documented fields,
-- `children` (the walk order) and `accept` (the visitor, Gamma et al., 1994).
global <const> require, type, ipairs, pairs, table, tostring, error

local core = require("hecate.core")
local errors = require("hecate.query.errors")

--- An immutable list of nodes (or of names) held by a node: read by index, measured with `#`, iterated with `ipairs`;
--- a write raises `hecate.core.ConformanceError`. Two lists are equal when their items are.
---@class hecate.query.NodeList
---@field [integer] any
---@overload fun(items: any[]): hecate.query.NodeList
local NodeList = core.value_class("NodeList")

---@param items any[]  copied, never adopted
function NodeList:init(items)
  local count = 0
  for index, item in ipairs(items) do
    self[index] = item
    count = count + 1
  end
  self.count = count
end

---@return integer
function NodeList:__len() return self.count end
core.finalise(NodeList)

--- A node of an expression tree. The tree is an immutable value: no builder changes a node, each returns a new one.
---
--- Every node has a `kind` (a string, the name of a relational-algebra operator or of an expression form) and the fields
--- that the kind documents; the fields of each kind are listed, in walk order, in the README of the package ("Node
--- kinds") and in `field_names`. `children` returns the nodes held by those fields in that
--- order; a translator numbers the bound parameters in the order of a depth-first, left-to-right walk.
---@class hecate.query.Node
---@field kind string  the kind of the node, one of the kinds documented in the README of the package
---@field field_names string[]  the documented fields of the kind, in walk order
---@field is_query? boolean  `true` on the nodes that denote a relation (`QueryExpression`), not on expressions
---@field is_statement? boolean  `true` on the data manipulation statements (`insert`, `update`, `delete`) and the database-schema definitions
---@overload fun(fields: table): hecate.query.Node
local Node = core.value_class("Node")

---@param fields table  the fields of the node, validated by the builder that calls this constructor
function Node:init(fields)
  for key, value in pairs(fields) do self[key] = value end
end

local function is_node(value) return core.is_instance_of(value, Node) end

--- Returns the nodes held by the fields of this node, in the order of the documented fields (lists are flattened).
---@return hecate.query.Node[] children
function Node:children()
  local children = {}
  for _, name in ipairs(self.field_names) do
    local value = self[name]
    if type(value) == "table" then
      if is_node(value) then
        children[#children + 1] = value
      elseif core.is_instance_of(value, NodeList) then
        for _, item in ipairs(value --[[@as any[] ]]) do
          if is_node(item) then children[#children + 1] = item end
        end
      end
    end
  end
  return children
end

--- Calls the handler that `visitor` has for the kind of this node, `visitor[kind](visitor, node)`, and returns its result.
---
--- Raises `hecate.query.UnsupportedNodeError` when `visitor` has no function for the kind.
---@param visitor table<string, fun(visitor: table, node: hecate.query.Node): any>  a table with one function per kind
---@return any result  what the handler returns
function Node:accept(visitor)
  local handler = visitor[self.kind]
  if type(handler) ~= "function" then
    error(errors.UnsupportedNodeError(("query.Node.accept: the visitor has no handler for the kind %q"):format(self.kind),
      { context = { kind = self.kind } }), 2)
  end
  return handler(visitor, self)
end

local function render(value)
  local kind = type(value)
  if kind == "string" then return ("%q"):format(value) end
  if kind == "table" then
    if is_node(value) then return tostring(value) end
    local parts = {}
    for _, item in ipairs(value) do parts[#parts + 1] = render(item) end
    return "[" .. table.concat(parts, ", ") .. "]"
  end
  return tostring(value)
end

--- Returns the canonical text of the tree: `kind(field=value, ...)`, fields in walk order, absent fields left out, strings
--- quoted, parameter values shown. It is a debugging and test aid, not SQL; it is deterministic.
---@return string text
function Node:__tostring()
  local parts = {}
  for _, name in ipairs(self.field_names) do
    local value = self[name]
    if value ~= nil then parts[#parts + 1] = name .. "=" .. render(value) end
  end
  return self.kind .. "(" .. table.concat(parts, ", ") .. ")"
end

core.finalise(Node)

--- Declares a finalised-later node class of a kind.
---@param name string  the class name
---@param base any  the base class (finalised)
---@param kind string
---@param field_names string[]
---@return table class  not finalised: the caller adds its methods, then finalises it
local function define(name, base, kind, field_names)
  local class = core.value_class(name, base)
  class.kind = kind
  class.field_names = field_names
  return class
end

--- Calls `visit(node)` for `root` and for every node under it, depth first in walk order, without entering a query node
--- (`is_query`) other than `root`: the nodes of a sub-query belong to that query, not to the expression that holds it.
---@param root hecate.query.Node
---@param visit fun(node: hecate.query.Node)
local function walk(root, visit)
  visit(root)
  for _, child in ipairs(root:children()) do
    if child.is_query ~= true then walk(child, visit) end
  end
end

--- Returns the first node of `kind` that `walk` reaches under `root`, or `nil`.
---@param root hecate.query.Node
---@param kind string
---@return hecate.query.Node? found
local function find_kind(root, kind)
  local found
  walk(root, function(visited) if found == nil and visited.kind == kind then found = visited end end)
  return found
end

return {
  Node = Node, NodeList = NodeList, define = define, is_node = is_node, walk = walk, find_kind = find_kind,
}
