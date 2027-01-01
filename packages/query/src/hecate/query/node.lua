-- The base of every node of an expression tree: an immutable value with a `kind`, an ordered list of documented fields,
-- `children` (the walk order) and `accept` (the visitor, Gamma et al., 1994).
global <const> require, type, ipairs, pairs, table, tostring, error, utf8, select

local core = require("hecate.core")
local errors = require("hecate.query.errors")

--- The deepest tree a node accepts, counted in nodes from a leaf (`depth`): it bounds the recursion of every consumer of a tree
--- (a translator, `tostring`, the checks of the builders) and the stack that a hostile or runaway builder loop could use.
local MAX_DEPTH <const> = 256
--- The most items of one list (`NodeList`, the operands of a connective, the items of an `in_list`, ...).
local MAX_ITEMS <const> = 10000
--- The most nodes a tree counts when every occurrence of a shared node is counted (`weight`): a tree that shares nodes
--- (`p = p:conjunction(p)`, repeated) is small in memory and exponentially large for a walk (CWE-407), so the size that every
--- consumer pays is bounded when the node is built.
local MAX_WEIGHT <const> = 1000000

--- Quotes `value` as one line of text: the quote, the backslash and every control character (also the line break) are
--- written as `\xNN`, so a value cannot break a log line or a message; a text longer than `limit` bytes is cut (on a character
--- boundary) and followed by its length. Bytes that are not valid UTF-8 are escaped too.
---@param value string
---@param limit? integer  the most bytes shown; 256 by default
---@return string quoted
local function quote(value, limit)
  limit = limit or 256
  local suffix = ""
  if #value > limit then
    local cut = limit
    while cut > 0 do
      local byte = value:byte(cut + 1)
      if byte == nil or byte < 0x80 or byte >= 0xC0 then break end
      cut = cut - 1
    end
    suffix = ("...(%d bytes)"):format(#value)
    value = value:sub(1, cut)
  end
  local pattern = utf8.len(value) and '[\0-\31\127"\\]' or '[\0-\31\127-\255"\\]'
  return '"' .. value:gsub(pattern, function(char) return ("\\x%02X"):format(char:byte()) end) .. suffix .. '"'
end

--- Names the type of `value` (`a string`, `a number`, `nil`), for a refusal of a **value**: a value often comes from a
--- request and an error ends in logs, so it is never quoted (CWE-532). `show` is for names and keys.
---@param value any
---@return string type_name
local function type_name(value)
  local kind = type(value)
  if kind == "nil" then return kind end
  return "a " .. kind
end

--- Shows a name or a key in a message or a context, bounded: a string is quoted (`quote`, at most 32 bytes), a number or a boolean is
--- written with `tostring`, anything else is shown as its type (never `__tostring` of a caller's object).
---@param value any
---@return string shown
local function show(value)
  local kind = type(value)
  if kind == "string" then return quote(value, 32) end
  if kind == "number" or kind == "boolean" or kind == "nil" then return tostring(value) end
  return kind
end

--- Raises an `InvalidExpressionError` for a limit that is exceeded (`too_deep`, `too_many_items`).
local function exceeded(operation, reason, message, context)
  context.reason = reason
  context.operation = operation
  error(errors.InvalidExpressionError(operation .. ": " .. message, { context = context }))
end

--- Raises `too_many_items` when `count` is more than the limit of a list.
---@param operation string
---@param count integer
---@param limit? integer  `MAX_ITEMS` by default; the parameters of a plan have the limit of a tree
local function check_count(operation, count, limit)
  limit = limit or MAX_ITEMS
  if count > limit then
    exceeded(operation, "too_many_items", ("a list holds at most %d items, got more (%d)"):format(limit, count),
      { limit = limit, count = count })
  end
end

--- Returns the length of the array `array` (a table argument of a builder) and raises `missing_operand` when it is not a
--- sequence: a hole (`{ 1, nil, 3 }`) or a key that is not a positive integer up to the length (`{ 1, x = 2 }`). Nothing is
--- ever truncated at a hole. A trailing `nil` (`{ "a", "b", nil }`) is not a hole: Lua cannot tell it from the end of the
--- array. A NULL is `query.null` and an absent value is an error. Raises `too_many_items` beyond the limit of a list.
---@param operation string
---@param array table
---@param what string  what the array is, for the message
---@param limit? integer  the most items; `MAX_ITEMS` by default
---@return integer length
local function sequence_length(operation, array, what, limit)
  local count = 0
  while array[count + 1] ~= nil do
    count = count + 1
    check_count(operation, count, limit)
  end
  for key in pairs(array) do
    if type(key) ~= "number" or key % 1 ~= 0 or key < 1 or key > count then
      exceeded(operation, "missing_operand",
        ("%s must be a sequence without holes (a NULL is query.null), found a value at %s after the end"):format(what,
          show(key)),
        { limit = MAX_ITEMS, count = count })
    end
  end
  return count
end

--- Returns the number of the values of a vararg (`select("#", ...)`) and raises `missing_operand` when one of them is
--- `nil` (a trailing `nil` included: it is written, so it is an error). A NULL is `query.null`.
---@param operation string
---@param what string  what the values are, for the message
---@param ... any
---@return integer count
local function argument_count(operation, what, ...)
  local count = select("#", ...)
  check_count(operation, count)
  local values = { ... }  -- one pass: `select(index, ...)` in the loop would copy the rest each time
  for index = 1, count do
    if values[index] == nil then
      exceeded(operation, "missing_operand", ("%s %d is nil: a NULL is query.null, and an absent value is an error"):format(what, index),
        { limit = MAX_ITEMS, count = count })
    end
  end
  return count
end

--- An immutable list of nodes (or of names) held by a node: read by index, measured with `#`, iterated with `ipairs`;
--- a write raises `hecate.core.ConformanceError`. Two lists are equal when their items are.
---@class hecate.query.NodeList
---@field [integer] any
---@overload fun(items: any[], limit?: integer): hecate.query.NodeList
local NodeList = core.value_class("NodeList")

--- Copies `items` into an immutable list.
--- Complexity: time O(n), space O(n)
--- n number of items
---@param items any[]  copied, never adopted
---@param limit? integer  the most items; `MAX_ITEMS` by default
function NodeList:init(items, limit)
  local count = 0
  for index, item in ipairs(items) do
    count = index
    check_count("query.NodeList", count, limit)
    self[index] = item
  end
  self.count = count
end

---@return integer
function NodeList:__len() return self.count end
core.finalise(NodeList)

--- The keys that a node takes from its class and never from its input: a caller that could set them would forge a node.
local RESERVED <const> = {
  kind = true, field_names = true, depth = true, is_query = true, is_statement = true, is_definition = true,
  is_constraint = true, is_alteration = true, is_data_type = true, weight = true,
}

--- A node of an expression tree. The tree is an immutable value: no builder changes a node, each returns a new one.
---
--- Every node has a `kind` (a string, the name of a relational-algebra operator or of an expression form) and the fields
--- that the kind documents; the fields of each kind are listed, in walk order, in the README of the package ("Node
--- kinds") and in `field_names`. `children` returns the nodes held by those fields in that
--- order; a translator numbers the bound parameters in the order of a depth-first, left-to-right walk.
---
--- `kind` and `field_names` belong to the class: a constructor given them (or `depth`, `is_query`, ...) raises
--- `hecate.query.InvalidExpressionError` (`reserved_field`), so that a table cannot pass for a node of another kind. A
--- node class called directly (`query.nodes.Selection`) does not validate its fields: the builders do, use them.
---@class hecate.query.Node
---@field kind string  the kind of the node, one of the kinds documented in the README of the package
---@field field_names string[]  the documented fields of the kind, in walk order
---@field depth integer  the height of the tree under this node, a leaf being 1; at most 256 (`too_deep`)
---@field weight integer  the number of nodes under this node, itself included, a node shared by two parents counted twice (the size of a walk); at most 1,000,000 (`too_large`)
---@field is_query? boolean  `true` on the nodes that denote a relation (`QueryExpression`), not on expressions
---@field is_statement? boolean  `true` on the data manipulation statements (`insert`, `update`, `delete`) and the database-schema definitions
---@overload fun(fields: table): hecate.query.Node
local Node = core.value_class("Node")

local function is_node(value) return core.is_instance_of(value, Node) end

--- Sets the fields of `self` from `fields` and computes `depth` and `weight` (O(children): those of a child are already known).
--- Used by the constructor of every node.
---@param self hecate.query.Node
---@param fields table
local function initialise(self, fields)
  -- The smallest reserved key is the one reported, so that the error does not depend on the order of `pairs`.
  local reserved
  for key in pairs(fields) do
    if RESERVED[key] and (reserved == nil or key < reserved) then reserved = key end
  end
  if reserved ~= nil then
    exceeded("query.Node", "reserved_field", ("the field %s belongs to the class of a node, it cannot be given"):format(
      quote(reserved, 32)), { field = reserved })
  end
  for key, value in pairs(fields) do self[key] = value end
  local deepest, weight = 0, 1
  for _, name in ipairs(self.field_names or {}) do
    local value = self[name]
    if type(value) == "table" then
      if is_node(value) then
        if value.depth > deepest then deepest = value.depth end
        weight = weight + value.weight
      elseif core.is_instance_of(value, NodeList) then
        for _, item in ipairs(value --[[@as any[] ]]) do
          if type(item) == "table" and is_node(item) then
            if item.depth > deepest then deepest = item.depth end
            weight = weight + item.weight
          end
        end
      end
    end
  end
  if deepest + 1 > MAX_DEPTH then
    exceeded("query.Node", "too_deep", ("a tree is at most %d nodes deep"):format(MAX_DEPTH), { limit = MAX_DEPTH })
  end
  if weight > MAX_WEIGHT then
    exceeded("query.Node", "too_large", ("a tree counts at most %d nodes, a shared node counted at each place it is used"):format(MAX_WEIGHT),
      { limit = MAX_WEIGHT })
  end
  self.weight = weight
  self.depth = deepest + 1
end

--- Sets the fields of the node and computes its `depth` and `weight`.
--- Complexity: time O(f + n), space O(f)
--- f number of fields given
--- n number of items in the lists those fields hold
---@param fields table  the fields of the node, validated by the builder that calls this constructor
function Node:init(fields) initialise(self, fields) end

--- Returns the nodes held by the fields of this node, in the order of the documented fields (lists are flattened).
--- Complexity: time O(n), space O(n)
--- n number of children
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
--- Complexity: time O(1), space O(1)
---@param visitor table<string, fun(visitor: table, node: hecate.query.Node): any>  a table with one function per kind
---@return any result  what the handler returns
function Node:accept(visitor)
  local handler = visitor[self.kind]
  if type(handler) ~= "function" then
    error(errors.UnsupportedNodeError(("query.Node.accept: the visitor has no handler for the kind %s"):format(quote(self.kind)),
      { context = { kind = self.kind } }))
  end
  return handler(visitor, self)
end

--- The most characters `describe` writes before it stops with `...`: a tree that shares nodes can be exponentially larger as
--- text than in memory.
local MAX_TEXT <const> = 1 << 20

local describe_node

local function describe_value(value, options, state, level)
  local kind = type(value)
  if kind == "string" then return quote(value) end
  if kind == "table" then
    if is_node(value) then return describe_node(value, options, state, level + 1) end
    -- a typed value (a date, a decimal) shows its canonical text
    if core.class_of(value) ~= nil and not core.is_instance_of(value, NodeList) then return tostring(value) end
    local parts = {}
    for _, item in ipairs(value) do parts[#parts + 1] = describe_value(item, options, state, level) end
    return "[" .. table.concat(parts, ", ") .. "]"
  end
  return tostring(value)
end

-- Plain Lua recursion (never through `tostring`, so no C boundary), bounded by the depth of the tree and by `MAX_TEXT`.
function describe_node(current, options, state, level)
  if level > MAX_DEPTH or state.size > MAX_TEXT then return "..." end
  local kind = current.kind
  if not options.values and (kind == "parameter" or kind == "constant") then
    local text = kind .. "(<" .. type(current.value) .. ">)"
    state.size = state.size + #text
    return text
  end
  local parts = {}
  for _, name in ipairs(current.field_names) do
    local value = current[name]
    if value ~= nil then
      local text = name .. "=" .. describe_value(value, options, state, level)
      state.size = state.size + #text
      parts[#parts + 1] = text
    end
  end
  return kind .. "(" .. table.concat(parts, ", ") .. ")"
end

--- Returns the canonical text of the tree: `kind(field=value, ...)`, fields in walk order, absent fields left out, strings
--- quoted on one line. It is a debugging aid, not SQL; it is deterministic. With `options.values` the values of the
--- `parameter` and `constant` nodes are shown, which is for tests only: by default a value is shown as its type
--- (`parameter(<string>)`), because a bound value can be a secret or personal data and `tostring` ends in logs and messages.
--- Complexity: time O(n * d), space O(n)
--- n number of characters of the text returned
--- d depth of the tree
---@param options? { values?: boolean }  `values`: show the bound values (tests only)
---@return string text
function Node:describe(options)
  return describe_node(self, options or {}, { size = 0 }, 1)
end

--- The canonical text of the tree, without the bound values: `node:describe()`.
---@return string text
function Node:__tostring() return describe_node(self, {}, { size = 0 }, 1) end

core.finalise(Node)

--- The tree node behind each attribute namespace (`query.relation(...)`), found through a weak table: the namespace has no
--- field or member that could reach it, so every attribute name stays free. Used inside the package only.
local namespaces = core.weak_table("k")

--- Records that `namespace` is the attribute namespace of the relation node `tree`.
---@param namespace table
---@param tree hecate.query.Node
local function register_namespace(namespace, tree) namespaces[namespace] = tree end

--- Returns the node behind `value` when it is an attribute namespace, else `nil`.
---@param value any
---@return hecate.query.Node?
local function namespace_node(value)
  if type(value) ~= "table" then return nil end
  return namespaces[value]
end

--- Every node class by class name and by kind, filled by `define`.
local classes, by_kind = {}, {}

--- Records a class of a node kind (`define` does it; a class declared without `define` calls it).
---@param name string
---@param class table
---@param kind string
local function register(name, class, kind)
  classes[name] = class
  by_kind[kind] = class
end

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
  register(name, class, kind)
  return class
end

--- Calls `visit(node)` for `root` and for every node under it, depth first in walk order, without entering a query node
--- (`is_query`) other than `root`: the nodes of a sub-query belong to that query, not to the expression that holds it. It
--- uses a stack, not recursion.
--- Complexity: time O(n), space O(n)
--- n number of nodes under `root`, a shared node counted at each use
---@param root hecate.query.Node
---@param visit fun(node: hecate.query.Node)
local function walk(root, visit)
  local stack, top = { root }, 1
  while top > 0 do
    local current = stack[top]
    stack[top] = nil
    top = top - 1
    visit(current)
    local children = current:children()
    for index = #children, 1, -1 do
      local child = children[index]
      if child.is_query ~= true then
        top = top + 1
        stack[top] = child
      end
    end
  end
end

--- Returns the first node of `kind` that `walk` reaches under `root`, or `nil`.
--- Complexity: time O(n), space O(n)
--- n number of nodes under `root`, a shared node counted at each use
---@param root hecate.query.Node
---@param kind string
---@return hecate.query.Node? found
local function find_kind(root, kind)
  local stack, top = { root }, 1
  while top > 0 do
    local current = stack[top]
    stack[top] = nil
    top = top - 1
    if current.kind == kind then return current end
    local children = current:children()
    for index = #children, 1, -1 do
      local child = children[index]
      if child.is_query ~= true then
        top = top + 1
        stack[top] = child
      end
    end
  end
  return nil
end

return {
  Node = Node, NodeList = NodeList, define = define, register = register, classes = classes, by_kind = by_kind,
  register_namespace = register_namespace, namespace_node = namespace_node,
  is_node = is_node, walk = walk, find_kind = find_kind, initialise = initialise, quote = quote,
  check_count = check_count, show = show, type_name = type_name, sequence_length = sequence_length, argument_count = argument_count, MAX_DEPTH = MAX_DEPTH, MAX_ITEMS = MAX_ITEMS,
  MAX_WEIGHT = MAX_WEIGHT,
}
