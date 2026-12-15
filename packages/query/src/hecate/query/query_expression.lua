-- Query expressions: relations and the operators of the relational algebra (Codd, 1970) that take a relation and give a
-- relation: selection, projection, rename, ordering, limit, offset, distinct. Each builder returns a new immutable node.
global <const> require, type, ipairs, pairs, error, math, tostring, select

local core = require("hecate.core")
local errors = require("hecate.query.errors")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")

local Node, NodeList, define = node.Node, node.NodeList, node.define
local Expression, Attribute = expression.Expression, expression.Attribute
local invalid, invalid_name, check_name = expression.invalid, expression.invalid_name, expression.check_name

--- The public constructors of this file, completed into `hecate.query` by `init.lua`.
---@class hecate.query
local public = {}

local M = { public = public }

--- A relation-valued node: a relation or the result of an operator on one. Its builders are the operators of the
--- relational algebra; none of them changes the receiver. `selection` is the SQL `WHERE`, `projection` the SQL `SELECT`
--- list: the names are those of Codd, the correspondence is in the glossary.
---@class hecate.query.QueryExpression : hecate.query.Node
---@overload fun(fields: table): hecate.query.QueryExpression
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local QueryExpression = core.value_class("QueryExpression", Node)

local Selection, Projection, Ordering, Limit, Offset, Distinct

local function is_expression(value) return core.is_instance_of(value, Expression) end

local function is_count(value) return math.type(value) == "integer" and value >= 0 end

--- Returns `self` restricted to the tuples that satisfy `predicate` (relational algebra selection, σ; SQL `WHERE`).
---
--- Raises `hecate.query.InvalidExpressionError` when `predicate` is not a predicate.
---@param predicate hecate.query.Expression|boolean  a comparison, a connective, `is_null`, `between`, `in_list`, `like`, a boolean attribute or a raw fragment
---@return hecate.query.Selection selection  a `selection` node
function QueryExpression:selection(predicate)
  local operation = "query.QueryExpression.selection"
  if core.is_instance_of(predicate, Node) and not is_expression(predicate) then
    invalid(operation, "not_a_predicate", "predicate must be a predicate, got a " .. predicate.kind .. " node")
  end
  return Selection({ input = self, predicate = expression.coerce_predicate(operation, predicate, "predicate") })
end

--- Returns `self` reduced to the given expressions, in order (relational algebra projection, π; SQL `SELECT` list). Without
--- projection, a translator selects every attribute. An item can be renamed with `rename`.
---
--- Raises `hecate.query.InvalidExpressionError` when there is no item or an item is not a value expression.
---@param ... hecate.query.Expression|boolean|number|string  the items; at least one
---@return hecate.query.Projection projection  a `projection` node
function QueryExpression:projection(...)
  local operation = "query.QueryExpression.projection"
  local items = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    return expression.coerce(op, value, what, true)
  end, ...)
  return Projection({ input = self, items = NodeList(items) })
end

--- Returns `self` ordered by the given keys; an expression that is not an order key is ascending. When an ordering
--- wraps another, the outer one is the one that applies.
---
--- Raises `hecate.query.InvalidExpressionError` when there is no key.
---@param ... hecate.query.Expression  order keys (`ascending`, `descending`) or expressions; at least one
---@return hecate.query.Ordering ordering  an `ordering` node
function QueryExpression:ordering(...)
  local operation = "query.QueryExpression.ordering"
  local keys = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    if is_expression(value) and value.kind == "order_key" then return value end
    return expression.coerce(op, value, what, false):ascending()
  end, ...)
  return Ordering({ input = self, keys = NodeList(keys) })
end

--- Returns `self` cut to its first `count` tuples (SQL `LIMIT`, `FETCH FIRST`, `TOP`).
---
--- Raises `hecate.query.InvalidExpressionError` unless `count` is a non-negative integer.
---@param count integer
---@return hecate.query.Limit limit  a `limit` node
function QueryExpression:limit(count)
  if not is_count(count) then
    invalid("query.QueryExpression.limit", "invalid_count", "count must be a non-negative integer, got " .. tostring(count))
  end
  return Limit({ input = self, count = count })
end

--- Returns `self` without its first `count` tuples (SQL `OFFSET`).
---
--- Raises `hecate.query.InvalidExpressionError` unless `count` is a non-negative integer.
---@param count integer
---@return hecate.query.Offset offset  an `offset` node
function QueryExpression:offset(count)
  if not is_count(count) then
    invalid("query.QueryExpression.offset", "invalid_count", "count must be a non-negative integer, got " .. tostring(count))
  end
  return Offset({ input = self, count = count })
end

--- Returns `self` without duplicate tuples (SQL `DISTINCT`).
---@return hecate.query.Distinct distinct  a `distinct` node
function QueryExpression:distinct() return Distinct({ input = self }) end

core.finalise(QueryExpression)

--- `input` restricted to the tuples that satisfy `predicate` (σ).
---@class hecate.query.Selection : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field predicate hecate.query.Expression
---@overload fun(fields: table): hecate.query.Selection
Selection = define("Selection", QueryExpression, "selection", { "input", "predicate" })

--- `input` reduced to `items` (π).
---@class hecate.query.Projection : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field items hecate.query.NodeList  non-empty value expressions
---@overload fun(fields: table): hecate.query.Projection
Projection = define("Projection", QueryExpression, "projection", { "input", "items" })

--- `input` ordered by `keys`.
---@class hecate.query.Ordering : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field keys hecate.query.NodeList  non-empty `order_key` nodes
---@overload fun(fields: table): hecate.query.Ordering
Ordering = define("Ordering", QueryExpression, "ordering", { "input", "keys" })

--- The first `count` tuples of `input`.
---@class hecate.query.Limit : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field count integer
---@overload fun(fields: table): hecate.query.Limit
Limit = define("Limit", QueryExpression, "limit", { "input", "count" })

--- `input` without its first `count` tuples.
---@class hecate.query.Offset : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field count integer
---@overload fun(fields: table): hecate.query.Offset
Offset = define("Offset", QueryExpression, "offset", { "input", "count" })

--- `input` without duplicate tuples.
---@class hecate.query.Distinct : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@overload fun(fields: table): hecate.query.Distinct
Distinct = define("Distinct", QueryExpression, "distinct", { "input" })

for _, class in ipairs({ Selection, Projection, Ordering, Limit, Offset, Distinct }) do core.finalise(class) end

-- Relation ---------------------------------------------------------------------------------------------------------

--- A named relation of the database, possibly renamed (aliased). Declared attribute names are readable as fields
--- (`users.id`); `attribute` reads any name.
---@class hecate.query.Relation : hecate.query.QueryExpression
---@field name string  the name of the relation in the database
---@field database_schema? string  the database schema that holds it (never "schema" alone: `hecate.schema` is another thing)
---@field alias? string  the name it is renamed to (ρ), which qualifies its attributes
---@field attribute_names hecate.query.NodeList  the declared attribute names, in order
---@field [string] any  a declared attribute (`hecate.query.Attribute`) or a method
---@overload fun(fields: table): hecate.query.Relation
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local Relation = core.value_class("Relation", QueryExpression)
Relation.kind = "relation"
Relation.field_names = { "name", "database_schema", "alias", "attribute_names" }

function Relation:init(fields)
  for key, value in pairs(fields) do self[key] = value end
  local qualifier = fields.alias or fields.name
  for _, attribute_name in ipairs(fields.attribute_names --[[@as string[] ]]) do
    self[attribute_name] = Attribute({ qualifier = qualifier, name = attribute_name })
  end
end

--- Returns the attribute `name` of this relation, declared or not, qualified by the alias or by the name.
---@param name string
---@return hecate.query.Attribute attribute
function Relation:attribute(name)
  check_name("query.Relation.attribute", "name", name)
  return Attribute({ qualifier = self.alias or self.name, name = name })
end

--- Returns this relation renamed to `alias` (relational algebra rename, ρ; SQL `AS`): its attributes are qualified by the
--- alias. Renaming a renamed relation replaces the alias.
---@param alias string
---@return hecate.query.Relation relation  a `relation` node with `alias`
function Relation:rename(alias)
  check_name("query.Relation.rename", "alias", alias)
  local names = {}
  for index, attribute_name in ipairs(self.attribute_names --[[@as string[] ]]) do names[index] = attribute_name end
  return Relation({
    name = self.name, database_schema = self.database_schema, alias = alias, attribute_names = NodeList(names),
  })
end
core.finalise(Relation)

local RESERVED <const> = { name = true, database_schema = true, alias = true, attribute_names = true }

--- Options of `query.relation`.
---@class hecate.query.RelationOptions
---@field database_schema? string  the database schema that holds the relation

--- Returns the relation `name`. `attribute_names` declares the attributes readable as fields of the result.
---
--- Raises `hecate.query.InvalidNameError` for a name that is not a non-empty string without NUL, a duplicated attribute
--- name, or an attribute name that is also a member of the relation (`name`, `selection`, ...: read it with `attribute`).
---@param name string  the name of the relation
---@param attribute_names? string[]  declared attribute names
---@param options? hecate.query.RelationOptions
---@return hecate.query.Relation relation
function public.relation(name, attribute_names, options)
  local operation = "query.relation"
  check_name(operation, "name", name)
  local database_schema
  if options ~= nil then
    if type(options) ~= "table" then error(core.ArgumentError(operation .. ": options must be a table"), 2) end
    for key in pairs(options) do
      if key ~= "database_schema" then
        error(core.ArgumentError(("%s: unknown option %s (known: database_schema)"):format(operation, tostring(key))), 2)
      end
    end
    if options.database_schema ~= nil then
      database_schema = check_name(operation, "database_schema", options.database_schema)
    end
  end
  local names, seen = {}, {}
  for index, attribute_name in ipairs(attribute_names or {}) do
    check_name(operation, "attribute name", attribute_name)
    if seen[attribute_name] then
      invalid_name(operation, "duplicate_name", ("attribute %q is declared twice"):format(attribute_name),
        { value = attribute_name })
    end
    if RESERVED[attribute_name] or Relation[attribute_name] ~= nil then
      invalid_name(operation, "reserved_name",
        ("attribute %q is also a member of a relation: read it with relation:attribute(%q)"):format(attribute_name, attribute_name),
        { value = attribute_name })
    end
    seen[attribute_name] = true
    names[index] = attribute_name
  end
  return Relation({ name = name, database_schema = database_schema, attribute_names = NodeList(names) })
end

M.QueryExpression = QueryExpression
M.Relation = Relation
return M
