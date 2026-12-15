-- Data manipulation statements: insert, update, delete, with `returning`. A statement is an immutable node like the others,
-- but it is not a relational expression: it denotes no relation, so no operator, join, set operator, sub-query or common
-- table expression accepts it (OQ-175). Only the structure is built; the capability check (`RETURNING`, `OUTPUT`) and the
-- text belong to the translators of `hecate.sql`.
global <const> require, type, ipairs, pairs, error, select, table, tostring

local core = require("hecate.core")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")
local query_expression = require("hecate.query.query_expression")

local Node, NodeList, define = node.Node, node.NodeList, node.define
local invalid, invalid_name, check_name = expression.invalid, expression.invalid_name, expression.check_name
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
Statement.is_statement = true
core.finalise(Statement)

--- The marker of the value that the database chooses (SQL `DEFAULT`). It is a node but not an `Expression`: it has no
--- builder and only `values` of an insert and the assignments of an update take it.
---@class hecate.query.Default : hecate.query.Node
---@overload fun(fields: table): hecate.query.Default
local Default = define("Default", Node, "default", {})
core.finalise(Default)

--- A row of values of an insert (SQL `VALUES (a, b)`).
---@class hecate.query.Row : hecate.query.Node
---@field items hecate.query.NodeList  one value expression, `null` or `default` per attribute name
---@overload fun(fields: table): hecate.query.Row
local Row = define("Row", Node, "row", { "items" })
core.finalise(Row)

--- The value given to one attribute by an update (SQL `name = value`).
---@class hecate.query.Assignment : hecate.query.Node
---@field name string  the attribute name
---@field value hecate.query.Node  a value expression, `null` or `default`
---@overload fun(fields: table): hecate.query.Assignment
local Assignment = define("Assignment", Node, "assignment", { "name", "value" })
core.finalise(Assignment)

--- `INSERT INTO relation (attribute_names) source [RETURNING ...]`.
---@class hecate.query.Insert : hecate.query.Statement
---@field relation hecate.query.Relation  the target, without alias
---@field attribute_names hecate.query.NodeList  non-empty, distinct names, in order
---@field rows? hecate.query.NodeList  non-empty `row` nodes (`values`); exclusive with `query`
---@field query? hecate.query.QueryExpression  the source of `INSERT ... SELECT` (`from`); exclusive with `rows`
---@field returning_items? hecate.query.NodeList  non-empty value expressions (`returning`)
---@overload fun(fields: table): hecate.query.Insert
local Insert = define("Insert", Statement, "insert", { "relation", "attribute_names", "rows", "query", "returning_items" })

--- `UPDATE relation SET assignments [WHERE predicate] [RETURNING ...]`.
---@class hecate.query.Update : hecate.query.Statement
---@field relation hecate.query.Relation  the target, possibly renamed
---@field assignments hecate.query.NodeList  non-empty `assignment` nodes, sorted by attribute name
---@field predicate? hecate.query.Expression  `where`
---@field unrestricted boolean  `all_rows()` was called: the absence of a predicate is intended
---@field returning_items? hecate.query.NodeList
---@overload fun(fields: table): hecate.query.Update
local Update = define("Update", Statement, "update", { "relation", "assignments", "predicate", "unrestricted", "returning_items" })

--- `DELETE FROM relation [WHERE predicate] [RETURNING ...]`.
---@class hecate.query.Delete : hecate.query.Statement
---@field relation hecate.query.Relation  the target, possibly renamed
---@field predicate? hecate.query.Expression  `where`
---@field unrestricted boolean  `all_rows()` was called: the absence of a predicate is intended
---@field returning_items? hecate.query.NodeList
---@overload fun(fields: table): hecate.query.Delete
local Delete = define("Delete", Statement, "delete", { "relation", "predicate", "unrestricted", "returning_items" })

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

--- Checks that `relation` is a `relation` node.
local function check_target(operation, relation)
  if not core.is_instance_of(relation, Relation) then
    local got = type(relation)
    if core.is_instance_of(relation, Node) then got = "a " .. (relation --[[@as hecate.query.Node]]).kind .. " node" end
    invalid(operation, "not_a_relation", "the target must be a relation (restrict it with where), got " .. got)
  end
  return relation --[[@as hecate.query.Relation]]
end

--- Turns a value of a row or of an assignment into a node: a literal is bound, `query.null` and `query.default` are kept.
local function coerce_value(operation, value, what, target_qualifier, in_values)
  if core.is_instance_of(value, Default) then return value end
  local coerced = expression.coerce(operation, value, what, true)
  refuse_aggregate(operation, coerced, what)
  if in_values then
    if node.find_kind(coerced, "attribute") then
      invalid(operation, "attribute_in_values", what .. " reads an attribute: a row of values reads none")
    end
  else
    check_scope(operation, coerced, target_qualifier, what)
  end
  return coerced
end

-- Insert -----------------------------------------------------------------------------------------------------------

--- Counts the contiguous items of an array and refuses holes (a `nil` is written `query.null`) and non-sequence keys.
local function sequence_length(operation, array, what)
  local count = 0
  while array[count + 1] ~= nil do count = count + 1 end
  for key in pairs(array) do
    if type(key) ~= "number" or key > count or key < 1 then
      invalid(operation, "missing_operand", ("%s must be a sequence without holes (a NULL is query.null), found a value at %s"):format(what, tostring(key)))
    end
  end
  return count
end

--- Returns this insert that takes `rows` as its source (SQL `VALUES`). Each row is an array with one value per attribute
--- name: a literal (bound as a parameter), an expression, `query.null` or `query.default`. A row reads no attribute and holds
--- no aggregate. The source is set once.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `missing_operand`, `arity_mismatch` with
--- `context.row`, `attribute_in_values`, `aggregate_misplaced`, `source_already_set`).
---@param ... (hecate.query.Expression|hecate.query.Default|boolean|number|string)[]  the rows; at least one
---@return hecate.query.Insert insert  an `insert` node with `rows`
function Insert:values(...)
  local operation = "query.Insert.values"
  local count = select("#", ...)
  if self.rows ~= nil or self.query ~= nil then
    invalid(operation, "source_already_set", "the insert has its source already (values or from)")
  end
  if count == 0 then invalid(operation, "empty_list", "at least one row is required") end
  local rows = {}
  local expected = #self.attribute_names
  for index = 1, count do
    local row = select(index, ...)
    if type(row) ~= "table" or core.is_instance_of(row, Node) then
      invalid(operation, "invalid_operand", ("row %d must be an array of values, got %s"):format(index,
        type(row) == "table" and "a node" or type(row)))
    end
    local length = sequence_length(operation, row, "row " .. index)
    if length ~= expected then
      invalid(operation, "arity_mismatch", ("row %d has %d values but the insert names %d attributes"):format(index, length, expected),
        { row = index, arity = length, names = expected })
    end
    local items = {}
    for position = 1, length do
      items[position] = coerce_value(operation, row[position], ("row %d value %d"):format(index, position), nil, true)
    end
    rows[index] = Row({ items = NodeList(items) })
  end
  return changed(self, { rows = NodeList(rows) })
end

--- Returns this insert that takes the result of `source` as its source (SQL `INSERT ... SELECT`). The arity of `source`
--- must equal the number of attribute names when it is known. The source is set once.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_query`, `arity_mismatch`, `source_already_set`).
---@param source hecate.query.QueryExpression
---@return hecate.query.Insert insert  an `insert` node with `query`
function Insert:from(source)
  local operation = "query.Insert.from"
  if self.rows ~= nil or self.query ~= nil then
    invalid(operation, "source_already_set", "the insert has its source already (values or from)")
  end
  check_query(operation, "source", source)
  local arity = (source --[[@as hecate.query.QueryExpression]]):arity()
  if arity ~= nil and arity ~= #self.attribute_names then
    invalid(operation, "arity_mismatch", ("the source has %d attributes but the insert names %d"):format(arity, #self.attribute_names),
      { arity = arity, names = #self.attribute_names })
  end
  return changed(self, { query = source })
end

--- Returns the insert into `relation` of the attributes `attribute_names`; give it a source with `values` or `from`. An
--- insert with neither is incomplete: a translator refuses it.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `aliased_target`, `invalid_operand`, `empty_list`) or
--- `hecate.query.InvalidNameError` (`invalid_name`, `duplicate_name`).
---@param relation hecate.query.Relation  a relation without alias
---@param attribute_names string[]  at least one, distinct
---@return hecate.query.Insert insert
function public.insert(relation, attribute_names)
  local operation = "query.insert"
  check_target(operation, relation)
  if relation.alias ~= nil then
    invalid(operation, "aliased_target", ("the target of an insert is not renamed (it is %q as %q)"):format(relation.name, relation.alias))
  end
  if type(attribute_names) ~= "table" or core.is_instance_of(attribute_names, Node) then
    invalid(operation, "invalid_operand", "attribute_names must be an array of names, got " .. type(attribute_names))
  end
  if #attribute_names == 0 then invalid(operation, "empty_list", "at least one attribute name is required") end
  local names, seen = {}, {}
  for index, name in ipairs(attribute_names) do
    check_name(operation, "attribute name", name)
    if seen[name] then
      invalid_name(operation, "duplicate_name", ("attribute %q is named twice"):format(name), { value = name })
    end
    seen[name] = true
    names[index] = name
  end
  return Insert({ relation = relation, attribute_names = NodeList(names) })
end

-- Update and delete ------------------------------------------------------------------------------------------------

--- Returns this statement restricted to the tuples that satisfy `predicate` (SQL `WHERE`). Set once; refused after
--- `all_rows`. Every attribute the predicate reads outside a sub-query is qualified by the target; no aggregate.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_predicate`, `missing_operand`, `aggregate_misplaced`,
--- `unknown_qualifier`, `where_already_set`, `conflicting_scope`).
---@param predicate hecate.query.Expression|boolean
---@return hecate.query.Statement statement  the same kind of statement, with `predicate`
local function where(self, predicate)
  local operation = ("query.%s.where"):format(CLASS_NAMES[self.kind])
  if self.predicate ~= nil then invalid(operation, "where_already_set", "the statement has a predicate already") end
  if self.unrestricted then invalid(operation, "conflicting_scope", "all_rows() was called: a statement is restricted or unrestricted, not both") end
  if core.is_instance_of(predicate, Node) and not expression.is_expression(predicate) then
    invalid(operation, "not_a_predicate", "predicate must be a predicate, got a " .. predicate.kind .. " node")
  end
  local checked = expression.coerce_predicate(operation, predicate, "predicate")
  refuse_aggregate(operation, checked, "predicate")
  check_scope(operation, checked, qualifier_of(self.relation), "predicate")
  return changed(self, { predicate = checked })
end

--- Returns this statement declared to apply to every tuple of the target (no `WHERE`). An update or a delete that has neither
--- `where` nor `all_rows` is incomplete, never silently unrestricted: a translator refuses it. Refused after `where`.
---
--- Raises `hecate.query.InvalidExpressionError` (`conflicting_scope`).
---@return hecate.query.Statement statement  the same kind of statement, with `unrestricted` true
local function all_rows(self)
  if self.predicate ~= nil then
    invalid(("query.%s.all_rows"):format(CLASS_NAMES[self.kind]), "conflicting_scope",
      "the statement has a predicate: it is restricted or unrestricted, not both")
  end
  return changed(self, { unrestricted = true })
end

Update.where, Delete.where = where, where
Update.all_rows, Delete.all_rows = all_rows, all_rows

--- Returns this statement that gives back the given expressions for each tuple it changes (SQL `RETURNING`, `OUTPUT`): attributes
--- of the target or expressions over them, named with `rename` when needed. Set once, at least one item, no aggregate, no
--- `default`. Whether the dialect has it is a translator's check.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `missing_operand`, `aggregate_misplaced`,
--- `unknown_qualifier`, `returning_already_set`).
---@param ... hecate.query.Expression|boolean|number|string  the items; at least one
---@return hecate.query.Statement statement  the same kind of statement, with `returning_items`
local function returning(self, ...)
  local operation = ("query.%s.returning"):format(CLASS_NAMES[self.kind])
  if self.returning_items ~= nil then invalid(operation, "returning_already_set", "the statement has a returning already") end
  local qualifier = qualifier_of(self.relation)
  local items = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    local item = expression.coerce(op, value, what, true)
    refuse_aggregate(op, item, what)
    check_scope(op, item, qualifier, what)
    return item
  end, ...)
  return changed(self, { returning_items = NodeList(items) })
end

Insert.returning, Update.returning, Delete.returning = returning, returning, returning

for _, class in ipairs({ Insert, Update, Delete }) do core.finalise(class) end

--- Returns the update of `relation` that sets each attribute of `assignments` to its value: a literal (bound as a parameter),
--- an expression over the attributes of the target, `query.null` or `query.default`. The assignments are sorted by attribute
--- name, so that the tree and its parameter order are deterministic. Restrict it with `where`, or declare `all_rows()`.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `invalid_operand`, `empty_list`, `aggregate_misplaced`,
--- `unknown_qualifier`) or `hecate.query.InvalidNameError` (`invalid_name`).
---@param relation hecate.query.Relation  a relation, possibly renamed
---@param assignments table<string, hecate.query.Expression|hecate.query.Default|boolean|number|string>  at least one
---@return hecate.query.Update update
function public.update(relation, assignments)
  local operation = "query.update"
  check_target(operation, relation)
  if type(assignments) ~= "table" or core.is_instance_of(assignments, Node) then
    invalid(operation, "invalid_operand", "assignments must be a table of attribute names to values, got " .. type(assignments))
  end
  local names = {}
  for name in pairs(assignments) do
    if type(name) ~= "string" then
      invalid(operation, "invalid_operand", "assignments must map attribute names to values, found the key " .. tostring(name))
    end
    check_name(operation, "attribute name", name)
    names[#names + 1] = name
  end
  if #names == 0 then invalid(operation, "empty_list", "at least one assignment is required") end
  table.sort(names)
  local list = {}
  for index, name in ipairs(names) do
    list[index] = Assignment({ name = name, value = coerce_value(operation, assignments[name], "the value of " .. name,
      qualifier_of(relation), false) })
  end
  return Update({ relation = relation, assignments = NodeList(list), unrestricted = false })
end

--- Returns the deletion from `relation` (SQL `DELETE FROM`). Restrict it with `where`, or declare `all_rows()`.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`).
---@param relation hecate.query.Relation  a relation, possibly renamed
---@return hecate.query.Delete delete
function public.delete(relation)
  check_target("query.delete", relation)
  return Delete({ relation = relation, unrestricted = false })
end

public.default = Default({})

M.Statement = Statement
M.Insert, M.Update, M.Delete = Insert, Update, Delete
return M
