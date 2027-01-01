-- Data manipulation statements: insert, update, delete, with `returning`. A statement is an immutable node like the others,
-- but it is not a relational expression: it denotes no relation, so no operator, join, set operator, sub-query or common
-- table expression accepts it (OQ-175). Only the structure is built; the capability check (`RETURNING`, `OUTPUT`) and the
-- text belong to the translators of `hecate.sql`, which call `statement:check()` first (an incomplete statement is refused).
global <const> require, type, ipairs, pairs, error, select, table

local core = require("hecate.core")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")
local query_expression = require("hecate.query.query_expression")

local Node, NodeList, define = node.Node, node.NodeList, node.define
local invalid, invalid_name, check_name = expression.invalid, expression.invalid_name, expression.check_name
local state_error = expression.state_error
local Relation, check_query = query_expression.Relation, query_expression.check_query

--- The public constructors of this file, completed into `hecate.query` by `init.lua`.
---@class hecate.query
local public = {}

local M = { public = public }

--- A statement: a node that changes the data (`insert`, `update`, `delete`). It is not a `QueryExpression`: it cannot be
--- joined, combined, nested or named by a common table expression. `is_statement` is `true` on it.
---@class hecate.query.Statement : hecate.query.Node
---@overload fun(fields: table): hecate.query.Statement
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local Statement = core.value_class("Statement", Node)
--- Marks every statement (data manipulation and definition); a statement is not a query expression.
Statement.is_statement = true

--- Checks that this statement is complete and returns it: an `insert` has a source (`values` or `from`), an `update` or a
--- `delete` has a `where` or declares `unrestricted()`. Otherwise it raises `hecate.query.InvalidExpressionError`
--- (`incomplete_statement`). **Every translator of `hecate.sql` calls it first**, and the conformance suite of the translators
--- verifies that. A definition is complete by construction: for it `check` returns the statement.
--- Complexity: time O(1), space O(1)
---@return hecate.query.Statement statement  `self`
function Statement:check() return self end
core.finalise(Statement)

--- The marker of the value that the database chooses (SQL `DEFAULT`). It is a node but not an `Expression`: it has no
--- builder and only `values` of an insert and the assignments of an update take it.
---@class hecate.query.Default : hecate.query.Node
---@overload fun(fields: table): hecate.query.Default
local Default = define("Default", Node, "default", {})
core.finalise(Default)

--- A tuple of values of an insert (SQL `VALUES (a, b)`).
---@class hecate.query.Tuple : hecate.query.Node
---@field items hecate.query.NodeList  one value expression, `null` or `default` per attribute name
---@overload fun(fields: table): hecate.query.Tuple
local Tuple = define("Tuple", Node, "tuple", { "items" })
core.finalise(Tuple)

--- The value given to one attribute by an update (SQL `name = value`).
---@class hecate.query.Assignment : hecate.query.Node
---@field name string  the attribute name
---@field value hecate.query.Node  a value expression, `null` or `default`
---@overload fun(fields: table): hecate.query.Assignment
local Assignment = define("Assignment", Node, "assignment", { "name", "value" })
core.finalise(Assignment)

--- `INSERT INTO relation (attribute_names) source [RETURNING ...]`.
---@class hecate.query.Insert : hecate.query.Statement
---@field relation hecate.query.Relation  the target node, without alias
---@field attribute_names hecate.query.NodeList  non-empty, distinct names, in order
---@field tuples? hecate.query.NodeList  non-empty `tuple` nodes (`values`); exclusive with `query`
---@field query? hecate.query.QueryExpression  the source of `INSERT ... SELECT` (`from`); exclusive with `tuples`
---@field returning_items? hecate.query.NodeList  non-empty value expressions (`returning`)
---@overload fun(fields: table): hecate.query.Insert
local Insert = define("Insert", Statement, "insert", { "relation", "attribute_names", "tuples", "query", "returning_items" })

--- `UPDATE relation SET assignments [WHERE predicate] [RETURNING ...]`.
---@class hecate.query.Update : hecate.query.Statement
---@field relation hecate.query.Relation  the target, possibly renamed
---@field assignments hecate.query.NodeList  non-empty `assignment` nodes, sorted by attribute name
---@field predicate? hecate.query.Expression  `where`
---@field covers_all boolean  `unrestricted()` was called: the absence of a predicate is intended
---@field returning_items? hecate.query.NodeList
---@overload fun(fields: table): hecate.query.Update
local Update = define("Update", Statement, "update", { "relation", "assignments", "predicate", "covers_all", "returning_items" })

--- `DELETE FROM relation [WHERE predicate] [RETURNING ...]`.
---@class hecate.query.Delete : hecate.query.Statement
---@field relation hecate.query.Relation  the target, possibly renamed
---@field predicate? hecate.query.Expression  `where`
---@field covers_all boolean  `unrestricted()` was called: the absence of a predicate is intended
---@field returning_items? hecate.query.NodeList
---@overload fun(fields: table): hecate.query.Delete
local Delete = define("Delete", Statement, "delete", { "relation", "predicate", "covers_all", "returning_items" })

local CLASSES <const> = { insert = Insert, update = Update, delete = Delete }
local CLASS_NAMES <const> = { insert = "Insert", update = "Update", delete = "Delete" }

--- Returns a copy of `statement` with `changes` applied: the receiver is never touched.
local function changed(statement, changes)
  local fields = {}
  for _, name in ipairs(statement.field_names) do fields[name] = statement[name] end
  for key, value in pairs(changes) do fields[key] = value end
  return CLASSES[statement.kind](fields)
end

local function qualifier_of(relation) return relation.alias or relation.name end

--- Refuses an aggregate in `root` (outside a sub-query): a statement has no grouping.
local function refuse_aggregate(operation, root, where)
  if node.find_kind(root, "aggregate") then
    invalid(operation, "aggregate_misplaced", "the " .. where .. " contains an aggregate: a statement has no grouping")
  end
end

--- Refuses an attribute that is not qualified by the target (outside a sub-query): a statement reads one relation only.
local function check_scope(operation, root, qualifier, where)
  node.walk(root, function(visited)
    ---@cast visited hecate.query.Attribute
    if visited.kind == "attribute" and visited.qualifier ~= qualifier then
      invalid(operation, "unknown_qualifier", ("the %s reads %s.%s but the statement provides %s"):format(
        where, visited.qualifier, visited.name, qualifier), { value = visited.qualifier })
    end
  end)
end

--- Checks that `relation` is the attribute namespace of a relation (not of a derived table) and returns its node.
local function check_target(operation, relation)
  local tree = node.namespace_node(relation)
  if tree == nil or not core.is_instance_of(tree, Relation) then
    ---@type string
    local got = type(relation)
    if tree ~= nil then
      got = "a derived table"
    elseif core.is_instance_of(relation, Node) then
      got = "a " .. (relation --[[@as hecate.query.Node]]).kind .. " node"
    end
    invalid(operation, "not_a_relation", "the target must be a relation made by query.relation(...), got " .. got)
  end
  return tree --[[@as hecate.query.Relation]]
end

--- Checks that `name` is an attribute of the target when the target is closed (made with `attribute_names`); an open target
--- accepts any name.
local function check_declared(operation, target, name)
  if #target.attribute_names == 0 then return end
  for _, declared in ipairs(target.attribute_names --[[@as string[] ]]) do
    if declared == name then return end
  end
  local listed = {}
  for index, declared in ipairs(target.attribute_names --[[@as string[] ]]) do
    if index > 20 then listed[#listed + 1] = "..." break end
    listed[#listed + 1] = declared
  end
  invalid_name(operation, "unknown_attribute", ("the relation %s declares no attribute %s (declared: %s)"):format(
    node.quote(target.name, 32), node.quote(name, 32), table.concat(listed, ", ")), { value = name })
end

--- Turns a value of a tuple or of an assignment into a node: a literal is bound, `query.null` and `query.default` are kept.
local function coerce_value(operation, value, what, target_qualifier, in_values)
  if core.is_instance_of(value, Default) then return value end
  local coerced = expression.coerce(operation, value, what, true)
  refuse_aggregate(operation, coerced, what)
  if in_values then
    if node.find_kind(coerced, "attribute") then
      invalid(operation, "attribute_in_values", what .. " reads an attribute: a tuple of values reads none")
    end
  else
    check_scope(operation, coerced, target_qualifier, what)
  end
  return coerced
end

-- Insert -----------------------------------------------------------------------------------------------------------

--- Returns this insert that takes `tuples` as its source (SQL `VALUES`). Each tuple is an array with one value per attribute
--- name: a literal (bound as a parameter), an expression, `query.null` or `query.default`. A tuple reads no attribute and holds
--- no aggregate. The source is set once.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `missing_operand`, `arity_mismatch` with
--- `context.tuple`, `attribute_in_values`, `aggregate_misplaced`, `too_many_items`) or `hecate.query.QueryStateError`
--- (`source_already_set`).
--- Complexity: time O(n * a + m + r), space O(n * a)
--- n number of tuples
--- a number of attribute names of the insert
--- m number of nodes of the values, a shared node counted at each use
--- r number of returning items of the insert
---@param ... (hecate.query.Expression|hecate.query.Default|hecate.query.TypedValue|boolean|number|string)[]  the tuples; at least one
---@return hecate.query.Insert insert  an `insert` node with `tuples`
function Insert:values(...)
  local operation = "query.Insert.values"
  local count = select("#", ...)
  if self.tuples ~= nil or self.query ~= nil then
    state_error(operation, "source_already_set", "the insert has its source already (values or from)")
  end
  if count == 0 then invalid(operation, "empty_list", "at least one tuple is required") end
  node.argument_count(operation, "tuple", ...)
  local given, tuples = { ... }, {}
  local expected = #self.attribute_names
  for index = 1, count do
    local tuple = given[index]
    if type(tuple) ~= "table" or core.is_instance_of(tuple, Node) then
      invalid(operation, "invalid_operand", ("tuple %d must be an array of values, got %s"):format(index,
        type(tuple) == "table" and "a node" or type(tuple)))
    end
    local length = node.sequence_length(operation, tuple, "tuple " .. index)
    if length ~= expected then
      invalid(operation, "arity_mismatch", ("tuple %d has %d values but the insert names %d attributes"):format(index, length, expected),
        { tuple = index, arity = length, names = expected })
    end
    local items = {}
    for position = 1, length do
      items[position] = coerce_value(operation, tuple[position], ("tuple %d value %d"):format(index, position), nil, true)
    end
    tuples[index] = Tuple({ items = NodeList(items) })
  end
  return changed(self, { tuples = NodeList(tuples) })
end

--- Returns this insert that takes the result of `source` as its source (SQL `INSERT ... SELECT`). The arity of `source`
--- must equal the number of attribute names when it is known. The source is set once.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_query`, `arity_mismatch`) or `hecate.query.QueryStateError`
--- (`source_already_set`).
--- Complexity: time O(q + a + r), space O(1)
--- q number of nodes of `source`
--- a number of attribute names of the insert
--- r number of returning items of the insert
---@param source hecate.query.QueryExpression|hecate.query.RelationNamespace
---@return hecate.query.Insert insert  an `insert` node with `query`
function Insert:from(source)
  local operation = "query.Insert.from"
  if self.tuples ~= nil or self.query ~= nil then
    state_error(operation, "source_already_set", "the insert has its source already (values or from)")
  end
  source = check_query(operation, "source", source)
  local arity = source:arity()
  if arity ~= nil and arity ~= #self.attribute_names then
    invalid(operation, "arity_mismatch", ("the source has %d attributes but the insert names %d"):format(arity, #self.attribute_names),
      { arity = arity, names = #self.attribute_names })
  end
  return changed(self, { query = source })
end

--- Returns the insert into `relation` of the attributes `attribute_names`; give it a source with `values` or `from`. An
--- insert with neither is incomplete: `check()` refuses it, and every translator calls `check()` first.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `aliased_target`, `invalid_operand`, `empty_list`) or
--- `hecate.query.InvalidNameError` (`invalid_name`, `duplicate_name`, `unknown_attribute` when `relation` is closed and a name
--- is not one of its `attribute_names`).
--- Complexity: time O(a + a * c), space O(a)
--- a number of attribute names given
--- c number of attribute names the relation declares (0 for an open relation)
---@param relation hecate.query.RelationNamespace  a relation without alias (`query.relation(name)`)
---@param attribute_names string[]  at least one, distinct
---@return hecate.query.Insert insert
function public.insert(relation, attribute_names)
  local operation = "query.insert"
  local target = check_target(operation, relation)
  if target.alias ~= nil then
    invalid(operation, "aliased_target", ("the target of an insert is not renamed (it is %q as %q)"):format(target.name, target.alias))
  end
  if type(attribute_names) ~= "table" or core.is_instance_of(attribute_names, Node) then
    invalid(operation, "invalid_operand", "attribute_names must be an array of names, got " .. type(attribute_names))
  end
  local count = node.sequence_length(operation, attribute_names, "attribute_names")
  if count == 0 then invalid(operation, "empty_list", "at least one attribute name is required") end
  local names, seen = {}, {}
  for index = 1, count do
    local name = attribute_names[index]
    check_name(operation, "attribute name", name)
    check_declared(operation, target, name)
    if seen[name] then
      invalid_name(operation, "duplicate_name", ("attribute %q is named twice"):format(name), { value = name })
    end
    seen[name] = true
    names[index] = name
  end
  return Insert({ relation = target, attribute_names = NodeList(names) })
end

-- Update and delete ------------------------------------------------------------------------------------------------

--- Whether `predicate` is a boolean literal: a `parameter` (or `constant`) of a boolean value.
local function is_boolean_literal(predicate)
  return (predicate.kind == "parameter" or predicate.kind == "constant") and type(predicate.value) == "boolean"
end

--- Whether `predicate` is a boolean literal, or a conjunction or disjunction whose operands are all boolean literals: a
--- predicate that does not read the tuples, so it does not restrict them. A shallow rule: a deeper constant predicate is the
--- author's to avoid.
local function is_constant_predicate(predicate)
  if is_boolean_literal(predicate) then return true end
  if predicate.kind == "conjunction" or predicate.kind == "disjunction" then
    for _, operand in ipairs(predicate.operands --[[@as hecate.query.Node[] ]]) do
      if not is_boolean_literal(operand) then return false end
    end
    return true
  end
  return false
end

--- The common rule of `where`: set once, refused after `unrestricted`; every attribute the predicate reads outside a sub-query is
--- qualified by the target; no aggregate.
local function restrict(self, predicate)
  local operation = ("query.%s.where"):format(CLASS_NAMES[self.kind])
  if self.predicate ~= nil then state_error(operation, "where_already_set", "the statement has a predicate already") end
  if self.covers_all then state_error(operation, "conflicting_scope", "unrestricted() was called: a statement is restricted or unrestricted, not both") end
  if core.is_instance_of(predicate, Node) and not expression.is_expression(predicate) then
    invalid(operation, "not_a_predicate", "predicate must be a predicate, got a " .. predicate.kind .. " node")
  end
  local checked = expression.coerce_predicate(operation, predicate, "predicate")
  if is_constant_predicate(checked) then
    invalid(operation, "constant_predicate",
      "the predicate is a boolean literal, it does not read the tuples and restricts nothing: use unrestricted() to cover every tuple")
  end
  refuse_aggregate(operation, checked, "predicate")
  check_scope(operation, checked, qualifier_of(self.relation), "predicate")
  return changed(self, { predicate = checked })
end

--- The common rule of `unrestricted`: refused after `where`.
local function unrestrict(self)
  if self.predicate ~= nil then
    state_error(("query.%s.unrestricted"):format(CLASS_NAMES[self.kind]), "conflicting_scope",
      "the statement has a predicate: it is restricted or unrestricted, not both")
  end
  return changed(self, { covers_all = true })
end

--- The common rule of `returning`: set once, at least one item, no aggregate, every attribute qualified by the target.
local function give_back(self, ...)
  local operation = ("query.%s.returning"):format(CLASS_NAMES[self.kind])
  if self.returning_items ~= nil then state_error(operation, "returning_already_set", "the statement has a returning already") end
  local qualifier = qualifier_of(self.relation)
  local items = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    local item = expression.coerce(op, value, what, true)
    refuse_aggregate(op, item, what)
    check_scope(op, item, qualifier, what)
    return item
  end, ...)
  return changed(self, { returning_items = NodeList(items) })
end

--- Returns this update restricted to the tuples that satisfy `predicate` (SQL `WHERE`). Set once; refused after `unrestricted`.
--- Every attribute the predicate reads outside a sub-query is qualified by the target; no aggregate.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_predicate`, `missing_operand`, `aggregate_misplaced`,
--- `unknown_qualifier`, `constant_predicate` for a boolean literal: use `unrestricted()`) or `hecate.query.QueryStateError`
--- (`where_already_set`, `conflicting_scope`).
--- Complexity: time O(m + k), space O(1)
--- m number of nodes of `predicate`, a shared node counted at each use
--- k number of assignments and returning items of the update
---@param predicate hecate.query.Expression|boolean
---@return hecate.query.Update update  an `update` node with `predicate`
function Update:where(predicate) return restrict(self, predicate) end

--- Returns this deletion restricted to the tuples that satisfy `predicate` (SQL `WHERE`); same rules as `Update:where`.
--- Complexity: time O(m + r), space O(1)
--- m number of nodes of `predicate`, a shared node counted at each use
--- r number of returning items of the deletion
---@param predicate hecate.query.Expression|boolean
---@return hecate.query.Delete delete  a `delete` node with `predicate`
function Delete:where(predicate) return restrict(self, predicate) end

--- Returns this update declared to apply to every tuple of the target (no `WHERE`). An update that has neither `where` nor
--- `unrestricted` is incomplete, never silently unrestricted: `check()` refuses it, and every translator calls `check()` first.
--- Refused after `where`.
---
--- Raises `hecate.query.QueryStateError` (`conflicting_scope`).
--- Complexity: time O(k), space O(1)
--- k number of assignments and returning items of the update
---@return hecate.query.Update update  an `update` node with `covers_all` true
function Update:unrestricted() return unrestrict(self) end

--- Returns this deletion declared to apply to every tuple of the target (no `WHERE`); same rules as `Update:unrestricted`.
--- Complexity: time O(r), space O(1)
--- r number of returning items of the deletion
---@return hecate.query.Delete delete  a `delete` node with `covers_all` true
function Delete:unrestricted() return unrestrict(self) end

--- Returns this insert that gives back the given expressions for each tuple it adds (SQL `RETURNING`, `OUTPUT`): attributes
--- of the target or expressions over them, named with `rename` when needed. Set once, at least one item, no aggregate, no
--- `default`. Whether the dialect has it is a translator's check.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `missing_operand`, `aggregate_misplaced`,
--- `unknown_qualifier`) or `hecate.query.QueryStateError` (`returning_already_set`).
--- Complexity: time O(n + m + k), space O(n)
--- n number of items
--- m number of nodes of the items, a shared node counted at each use
--- k number of attribute names and tuples of the insert
---@param ... hecate.query.Expression|hecate.query.TypedValue|boolean|number|string  the items; at least one
---@return hecate.query.Insert insert  an `insert` node with `returning_items`
function Insert:returning(...) return give_back(self, ...) end

--- Returns this update that gives back the given expressions for each tuple it changes; same rules as `Insert:returning`.
--- Complexity: time O(n + m + k), space O(n)
--- n number of items
--- m number of nodes of the items, a shared node counted at each use
--- k number of assignments of the update
---@param ... hecate.query.Expression|hecate.query.TypedValue|boolean|number|string  the items; at least one
---@return hecate.query.Update update  an `update` node with `returning_items`
function Update:returning(...) return give_back(self, ...) end

--- Returns this deletion that gives back the given expressions for each tuple it removes; same rules as `Insert:returning`.
--- Complexity: time O(n + m), space O(n)
--- n number of items
--- m number of nodes of the items, a shared node counted at each use
---@param ... hecate.query.Expression|hecate.query.TypedValue|boolean|number|string  the items; at least one
---@return hecate.query.Delete delete  a `delete` node with `returning_items`
function Delete:returning(...) return give_back(self, ...) end

--- Checks that this insert has a source (`values` or `from`) and returns it; see `Statement:check`.
---
--- Raises `hecate.query.InvalidExpressionError` (`incomplete_statement`, `context.missing` is `source`).
--- Complexity: time O(1), space O(1)
---@return hecate.query.Insert insert  `self`
function Insert:check()
  if self.tuples == nil and self.query == nil then
    invalid("query.Insert.check", "incomplete_statement", "the insert has no source: call values(...) or from(query)", { missing = "source" })
  end
  return self
end

--- The common rule of `check` of an update and a deletion: a `where` or `unrestricted()`.
local function check_scope_declared(self)
  if self.predicate == nil and self.covers_all ~= true then
    invalid(("query.%s.check"):format(CLASS_NAMES[self.kind]), "incomplete_statement",
      "the statement has neither where(predicate) nor unrestricted(): it is never silently unrestricted", { missing = "where" })
  end
  return self
end

--- Checks that this update has a `where` or `unrestricted()` and returns it; see `Statement:check`.
---
--- Raises `hecate.query.InvalidExpressionError` (`incomplete_statement`, `context.missing` is `where`).
--- Complexity: time O(1), space O(1)
---@return hecate.query.Update update  `self`
function Update:check() return check_scope_declared(self) end

--- Checks that this deletion has a `where` or `unrestricted()` and returns it; see `Statement:check`.
---
--- Raises `hecate.query.InvalidExpressionError` (`incomplete_statement`, `context.missing` is `where`).
--- Complexity: time O(1), space O(1)
---@return hecate.query.Delete delete  `self`
function Delete:check() return check_scope_declared(self) end

for _, class in ipairs({ Insert, Update, Delete }) do core.finalise(class) end

--- Returns the update of `relation` that sets each attribute of `assignments` to its value: a literal (bound as a parameter),
--- an expression over the attributes of the target, `query.null` or `query.default`. The assignments are sorted by attribute
--- name, so that the tree and its parameter order are deterministic. Restrict it with `where`, or declare `unrestricted()`.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `invalid_operand`, `empty_list`, `aggregate_misplaced`,
--- `unknown_qualifier`) or `hecate.query.InvalidNameError` (`invalid_name`, `unknown_attribute` when `relation` is closed and a
--- name is not one of its `attribute_names`).
--- Complexity: time O(n log n + n * c + m), space O(n)
--- n number of assignments
--- c number of attribute names the relation declares (0 for an open relation)
--- m number of nodes of the values, a shared node counted at each use
---@param relation hecate.query.RelationNamespace  a relation, possibly renamed (`query.relation(name, { alias = ... })`)
---@param assignments table<string, hecate.query.Expression|hecate.query.Default|hecate.query.TypedValue|boolean|number|string>  at least one
---@return hecate.query.Update update
function public.update(relation, assignments)
  local operation = "query.update"
  local target = check_target(operation, relation)
  if type(assignments) ~= "table" or core.is_instance_of(assignments, Node) then
    invalid(operation, "invalid_operand", "assignments must be a table of attribute names to values, got " .. type(assignments))
  end
  local names = {}
  for name in pairs(assignments) do
    if type(name) ~= "string" then
      invalid(operation, "invalid_operand", "assignments must map attribute names to values, found the key " .. node.show(name))
    end
    check_name(operation, "attribute name", name)
    check_declared(operation, target, name)
    names[#names + 1] = name
  end
  if #names == 0 then invalid(operation, "empty_list", "at least one assignment is required") end
  table.sort(names)
  local list = {}
  for index, name in ipairs(names) do
    list[index] = Assignment({ name = name, value = coerce_value(operation, assignments[name], "the value of " .. name,
      qualifier_of(target), false) })
  end
  return Update({ relation = target, assignments = NodeList(list), covers_all = false })
end

--- Returns the deletion from `relation` (SQL `DELETE FROM`). Restrict it with `where`, or declare `unrestricted()`.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`).
--- Complexity: time O(1), space O(1)
---@param relation hecate.query.RelationNamespace  a relation, possibly renamed
---@return hecate.query.Delete delete
function public.delete(relation)
  return Delete({ relation = check_target("query.delete", relation), covers_all = false })
end

public.default = Default({})

M.Statement = Statement
M.Insert, M.Update, M.Delete = Insert, Update, Delete
return M
