-- Query expressions: relations and the operators of the relational algebra (Codd, 1970) that take a relation and give a
-- relation: selection, projection, rename, ordering, limit, offset, distinct, join, union, intersection, difference,
-- grouping and having; and the nodes that hold a query: sub-queries and common table expressions. Each builder returns a
-- new immutable node. A relation is read through its attribute namespace (`query.relation`), which holds only attributes;
-- `query.from` gives the query over it.
global <const> require, type, ipairs, pairs, error, math, select, table

local core = require("hecate.core")
local errors = require("hecate.query.errors")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")
local relation_namespace = require("hecate.query.namespace")
local data_type = require("hecate.query.data_type")

local Node, NodeList, define = node.Node, node.NodeList, node.define
local Expression, Attribute = expression.Expression, expression.Attribute
local invalid, invalid_name, check_name = expression.invalid, expression.invalid_name, expression.check_name
local read_options = expression.read_options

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

local Selection, Projection, Ordering, Limit, Offset, Distinct, Join, Grouping, Having, RenamedQuery, ScalarQuery, Exists
local Union, Intersection, Difference

local function is_expression(value) return core.is_instance_of(value, Expression) end

--- A query is a node of the class `QueryExpression` (a relation or the result of an operator).
local function is_query(value) return core.is_instance_of(value, QueryExpression) end

--- Checks that `value` is a query, or the attribute namespace of a relation (the whole relation), and returns the query node.
---@return hecate.query.QueryExpression query
local function check_query(operation, what, value)
  local tree = node.namespace_node(value)
  if tree ~= nil then return tree --[[@as hecate.query.QueryExpression]] end
  if not is_query(value) then
    ---@type string
    local got = type(value)
    if is_expression(value) then
      got = "an expression"
    elseif core.is_instance_of(value, Node) then
      local found = value --[[@as hecate.query.Node]]
      got = "a " .. found.kind .. " node" .. (found.is_statement and " (a statement is not a query)" or "")
    end
    invalid(operation, "not_a_query", what .. " must be a query, got " .. got)
  end
  return value
end

--- Refuses an aggregate in `predicate` (outside a sub-query): an aggregate is computed after the selection (SQL `WHERE`) and
--- after the join condition, so it belongs to a `having` or a projection.
local function refuse_aggregate(operation, predicate, where)
  if node.find_kind(predicate, "aggregate") then
    invalid(operation, "aggregate_misplaced", "the predicate of " .. where .. " contains an aggregate: use having")
  end
end

--- The qualifiers (alias, else name) that a join input provides, or `nil` for an input that has no name of its own: a relation,
--- a derived table (`renamed_query`) and a join are named; any other query must become a derived table first (`relation(query, { alias })`).
---@return string[]?
local function qualifiers(input)
  ---@cast input any
  if input.kind == "relation" then return { input.alias or input.name } end
  if input.kind == "renamed_query" then return { input.alias } end
  if input.kind == "join" then
    local list = {}
    for _, qualifier in ipairs(qualifiers(input.left) or {}) do list[#list + 1] = qualifier end
    for _, qualifier in ipairs(qualifiers(input.right) or {}) do list[#list + 1] = qualifier end
    return list
  end
  return nil
end

--- The number of attributes of the result when it is known, else `nil`: a projection counts its items, a relation its
--- declared attributes (none declared: unknown), a join the sum of its inputs, a set operator the arity of its left input.
local ARITY <const> = {
  relation = function(q) return #q.attribute_names > 0 and #q.attribute_names or nil end,
  projection = function(q) return #q.items end,
  selection = function(q) return q.input:arity() end,
  ordering = function(q) return q.input:arity() end,
  limit = function(q) return q.input:arity() end,
  offset = function(q) return q.input:arity() end,
  distinct = function(q) return q.input:arity() end,
  having = function(q) return q.input:arity() end,
  renamed_query = function(q) return q.input:arity() end,
  with = function(q) return q.body:arity() end,
  join = function(q)
    local left, right = q.left:arity(), q.right:arity()
    return left and right and left + right or nil
  end,
  union = function(q) return q.left:arity() or q.right:arity() end,
  intersection = function(q) return q.left:arity() or q.right:arity() end,
  difference = function(q) return q.left:arity() or q.right:arity() end,
}

--- Returns the number of attributes of the result of this query when it can be known from the tree, else `nil`: a projection
--- counts its items, a relation its declared attributes, a join the sum of its inputs; a grouping is unknown until it is
--- projected. A set operator, `in_query` and `scalar` use it to refuse queries of different arity.
--- Complexity: time O(n), space O(1)
--- n number of nodes of the query
---@return integer? arity
function QueryExpression:arity()
  local rule = ARITY[self.kind]
  return rule and rule(self) or nil
end

local function is_count(value) return math.type(value) == "integer" and value >= 0 end

--- Returns `self` restricted to the tuples that satisfy `predicate` (relational algebra selection, σ; SQL `WHERE`).
---
--- Raises `hecate.query.InvalidExpressionError` when `predicate` is not a predicate.
--- Complexity: time O(m), space O(1)
--- m number of nodes of `predicate`, a shared node counted at each use
---@param predicate hecate.query.Expression|boolean  a comparison, a connective, `is_null`, `between`, `in_list`, `like`, a boolean attribute or a raw fragment
---@return hecate.query.Selection selection  a `selection` node
function QueryExpression:selection(predicate)
  local operation = "query.QueryExpression.selection"
  if core.is_instance_of(predicate, Node) and not is_expression(predicate) then
    invalid(operation, "not_a_predicate", "predicate must be a predicate, got a " .. predicate.kind .. " node")
  end
  local checked = expression.coerce_predicate(operation, predicate, "predicate")
  refuse_aggregate(operation, checked, "a selection")
  return Selection({ input = self, predicate = checked })
end

--- Returns `self` reduced to the given expressions, in order (relational algebra projection, π; SQL `SELECT` list). Without
--- projection, a translator selects every attribute. An item can be renamed with `rename`.
---
--- Raises `hecate.query.InvalidExpressionError` when there is no item or an item is not a value expression.
--- Complexity: time O(n), space O(n)
--- n number of items
---@param ... hecate.query.Expression|boolean|number|string  the items; at least one
---@return hecate.query.Projection projection  a `projection` node
function QueryExpression:projection(...)
  local operation = "query.QueryExpression.projection"
  local items = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    return expression.coerce(op, value, what, true)
  end, ...)
  return Projection({ input = self, items = NodeList(items) })
end

--- Returns `self` ordered by the given keys; an expression that is not an order key is ascending. An ordering applied
--- directly on an ordering is refused (`ordering_of_ordering`): give all the keys to one `ordering(...)` call.
---
--- Raises `hecate.query.InvalidExpressionError` when there is no key or `self` is an ordering.
--- Complexity: time O(n), space O(n)
--- n number of items
---@param ... hecate.query.Expression  order keys (`ascending`, `descending`) or expressions; at least one
---@return hecate.query.Ordering ordering  an `ordering` node
function QueryExpression:ordering(...)
  local operation = "query.QueryExpression.ordering"
  if self.kind == "ordering" then
    invalid(operation, "ordering_of_ordering",
      "an ordering applied directly on an ordering is refused: give all the keys to one ordering(...) call")
  end
  local keys = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    if is_expression(value) and value.kind == "order_key" then return value end
    return expression.coerce(op, value, what, false):ascending()
  end, ...)
  return Ordering({ input = self, keys = NodeList(keys) })
end

--- Returns `self` cut to its first `count` tuples (SQL `LIMIT`, `FETCH FIRST`, `TOP`).
---
--- Raises `hecate.query.InvalidExpressionError` unless `count` is a non-negative integer.
--- Complexity: time O(1), space O(1)
---@param count integer
---@return hecate.query.Limit limit  a `limit` node
function QueryExpression:limit(count)
  if not is_count(count) then
    invalid("query.QueryExpression.limit", "invalid_count", "count must be a non-negative integer, got " .. node.type_name(count))
  end
  return Limit({ input = self, count = count })
end

--- Returns `self` without its first `count` tuples (SQL `OFFSET`). An offset applied directly on a limit is refused
--- (`offset_of_limit`): write `offset(m):limit(n)`.
---
--- Raises `hecate.query.InvalidExpressionError` unless `count` is a non-negative integer, or when `self` is a limit.
--- Complexity: time O(1), space O(1)
---@param count integer
---@return hecate.query.Offset offset  an `offset` node
function QueryExpression:offset(count)
  if not is_count(count) then
    invalid("query.QueryExpression.offset", "invalid_count", "count must be a non-negative integer, got " .. node.type_name(count))
  end
  if self.kind == "limit" then
    invalid("query.QueryExpression.offset", "offset_of_limit",
      "an offset applied directly on a limit is refused: write offset(m):limit(n)")
  end
  return Offset({ input = self, count = count })
end

--- Returns `self` without duplicate tuples (SQL `DISTINCT`).
--- Complexity: time O(1), space O(1)
---@return hecate.query.Distinct distinct  a `distinct` node
function QueryExpression:distinct() return Distinct({ input = self }) end

local function join(self, other, join_type, on, operation)
  other = check_query(operation, "the other input", other)
  local own, theirs = qualifiers(self), qualifiers(other)
  if own == nil or theirs == nil then
    invalid(operation, "unnamed_input", ("a join input must be a relation, a join or a derived table, got a %s node: give it an alias with relation(query, { alias = ... })")
      :format((own == nil and self or other).kind))
  end
  ---@cast own string[]
  ---@cast theirs string[]
  local provided = {}
  for _, qualifier in ipairs(own) do provided[qualifier] = true end
  for _, qualifier in ipairs(theirs) do
    if provided[qualifier] then
      invalid_name(operation, "ambiguous_qualifier", ("both inputs are qualified %q: rename one of them"):format(qualifier),
        { value = qualifier })
    end
    provided[qualifier] = true
  end
  local predicate
  if join_type ~= "cross" then
    predicate = expression.coerce_predicate(operation, on, "on")
    refuse_aggregate(operation, predicate, "a join")
    node.walk(predicate, function(visited)
      ---@cast visited hecate.query.Attribute
      if visited.kind == "attribute" and not provided[visited.qualifier] then
        invalid(operation, "unknown_qualifier", ("the condition reads %s.%s but the inputs of the join provide %s"):format(
          visited.qualifier, visited.name, table.concat(own, ", ") .. ", " .. table.concat(theirs, ", ")),
          { value = visited.qualifier })
      end
    end)
  end
  return Join({ join_type = join_type, left = self, right = other, on = predicate })
end

--- Returns the inner join of `self` and `other` on `on` (relational algebra join, ⋈; SQL `INNER JOIN ... ON`).
---
--- Each input is a relation namespace (`query.relation(...)`, also a derived table), or a join; its qualifier is its alias, else its name, and the qualifiers of
--- the two inputs must differ (`ambiguous_qualifier`: rename one, as for a self-join). Every attribute `on` reads must be
--- qualified by one of the two inputs (`unknown_qualifier`). `on` holds no aggregate (`aggregate_misplaced`).
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_query`, `unnamed_input`, `not_a_predicate`, `unknown_qualifier`,
--- `aggregate_misplaced`) or `hecate.query.InvalidNameError` (`ambiguous_qualifier`).
--- Complexity: time O(k^2 + m), space O(1)
--- k number of relations the two inputs name
--- m number of nodes of `on`, a shared node counted at each use
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression  a relation namespace or a join
---@param on hecate.query.Expression|boolean  the join predicate
---@return hecate.query.Join join  a `join` node, `join_type` `inner`
function QueryExpression:join(other, on) return join(self, other, "inner", on, "query.QueryExpression.join") end

--- Returns the left outer join (SQL `LEFT JOIN ... ON`); same rules as `join`.
--- Complexity: time O(k^2 + m), space O(1)
--- k number of relations the two inputs name
--- m number of nodes of `on`, a shared node counted at each use
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@param on hecate.query.Expression|boolean
---@return hecate.query.Join join  a `join` node, `join_type` `left`
function QueryExpression:left_join(other, on) return join(self, other, "left", on, "query.QueryExpression.left_join") end

--- Returns the right outer join (SQL `RIGHT JOIN ... ON`); same rules as `join`.
--- Complexity: time O(k^2 + m), space O(1)
--- k number of relations the two inputs name
--- m number of nodes of `on`, a shared node counted at each use
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@param on hecate.query.Expression|boolean
---@return hecate.query.Join join  a `join` node, `join_type` `right`
function QueryExpression:right_join(other, on) return join(self, other, "right", on, "query.QueryExpression.right_join") end

--- Returns the full outer join (SQL `FULL JOIN ... ON`); same rules as `join`.
--- Complexity: time O(k^2 + m), space O(1)
--- k number of relations the two inputs name
--- m number of nodes of `on`, a shared node counted at each use
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@param on hecate.query.Expression|boolean
---@return hecate.query.Join join  a `join` node, `join_type` `full`
function QueryExpression:full_join(other, on) return join(self, other, "full", on, "query.QueryExpression.full_join") end

--- Returns the Cartesian product of `self` and `other` (SQL `CROSS JOIN`); no predicate; same rules as `join` for the inputs.
--- Complexity: time O(k^2), space O(1)
--- k number of relations the two inputs name
---@param other hecate.query.QueryExpression
---@return hecate.query.Join join  a `join` node, `join_type` `cross`, without `on`
function QueryExpression:cross_join(other) return join(self, other, "cross", nil, "query.QueryExpression.cross_join") end

local function set_operator(class, self, other, all, operation)
  other = check_query(operation, "the other query", other)
  local own, theirs = self:arity(), other:arity()
  if own ~= nil and theirs ~= nil and own ~= theirs then
    invalid(operation, "arity_mismatch", ("the queries have %d and %d attributes: a set operator needs the same arity"):format(own, theirs),
      { left = own, right = theirs })
  end
  return class({ left = self, right = other, all = all })
end

--- Returns the union of `self` and `other`, duplicates removed (relational algebra union, ∪; SQL `UNION`). The two queries
--- must have the same arity when both are known (`arity_mismatch`); a translator or the database checks the rest.
--- Complexity: time O(n), space O(1)
--- n number of nodes of the two queries
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@return hecate.query.QueryExpression union  a `union` node, `all` false
function QueryExpression:union(other) return set_operator(Union, self, other, false, "query.QueryExpression.union") end

--- Returns the union that keeps duplicates (SQL `UNION ALL`).
--- Complexity: time O(n), space O(1)
--- n number of nodes of the two queries
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@return hecate.query.QueryExpression union  a `union` node, `all` true
function QueryExpression:union_all(other) return set_operator(Union, self, other, true, "query.QueryExpression.union_all") end

--- Returns the tuples of both `self` and `other` (relational algebra intersection, ∩; SQL `INTERSECT`).
--- Complexity: time O(n), space O(1)
--- n number of nodes of the two queries
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@return hecate.query.QueryExpression intersection  an `intersection` node, `all` false
function QueryExpression:intersection(other)
  return set_operator(Intersection, self, other, false, "query.QueryExpression.intersection")
end

--- Returns the intersection that keeps duplicates (SQL `INTERSECT ALL`).
--- Complexity: time O(n), space O(1)
--- n number of nodes of the two queries
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@return hecate.query.QueryExpression intersection  an `intersection` node, `all` true
function QueryExpression:intersection_all(other)
  return set_operator(Intersection, self, other, true, "query.QueryExpression.intersection_all")
end

--- Returns the tuples of `self` that are not in `other` (relational algebra difference, −; SQL `EXCEPT`; Oracle `MINUS`).
--- Complexity: time O(n), space O(1)
--- n number of nodes of the two queries
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@return hecate.query.QueryExpression difference  a `difference` node, `all` false
function QueryExpression:difference(other)
  return set_operator(Difference, self, other, false, "query.QueryExpression.difference")
end

--- Returns the difference that keeps duplicates (SQL `EXCEPT ALL`).
--- Complexity: time O(n), space O(1)
--- n number of nodes of the two queries
---@param other hecate.query.RelationNamespace|hecate.query.QueryExpression
---@return hecate.query.QueryExpression difference  a `difference` node, `all` true
function QueryExpression:difference_all(other)
  return set_operator(Difference, self, other, true, "query.QueryExpression.difference_all")
end

--- Returns `self` grouped by the given keys (SQL `GROUP BY`). Project the keys and aggregates (`projection`) and filter the
--- groups with `having`. A key is a value expression and holds no aggregate.
---
--- Raises `hecate.query.InvalidExpressionError` when there is no key or a key holds an aggregate (`aggregate_misplaced`).
--- Complexity: time O(n + m), space O(n)
--- n number of keys
--- m number of nodes of the keys, a shared node counted at each use
---@param ... hecate.query.Expression|boolean|number|string  the grouping keys; at least one
---@return hecate.query.Grouping grouping  a `grouping` node
function QueryExpression:grouping(...)
  local operation = "query.QueryExpression.grouping"
  local keys = expression.coerce_all(operation, select("#", ...), function(op, value, what)
    local key = expression.coerce(op, value, what, false)
    refuse_aggregate(op, key, "a grouping key")
    return key
  end, ...)
  return Grouping({ input = self, keys = NodeList(keys) })
end

--- Returns `self` restricted to the groups that satisfy `predicate` (SQL `HAVING`); `predicate` may hold aggregates.
--- `self` must be a `grouping` or a `having` (`not_grouped`).
--- Complexity: time O(1), space O(1)
---@param predicate hecate.query.Expression|boolean
---@return hecate.query.Having having  a `having` node
function QueryExpression:having(predicate)
  local operation = "query.QueryExpression.having"
  if self.kind ~= "grouping" and self.kind ~= "having" then
    invalid(operation, "not_grouped", "having applies to a grouping, got a " .. self.kind .. " node")
  end
  return Having({ input = self, predicate = expression.coerce_predicate(operation, predicate, "predicate") })
end

--- Returns this query as a value expression, a scalar sub-query: it must give one attribute and at most one tuple, which
--- the database checks. Raises `arity_mismatch` when the known arity is not 1.
--- Complexity: time O(n), space O(1)
--- n number of nodes of the query
---@return hecate.query.Expression scalar  a `scalar_query` node
function QueryExpression:scalar()
  local arity = self:arity()
  if arity ~= nil and arity ~= 1 then
    invalid("query.QueryExpression.scalar", "arity_mismatch", ("a scalar sub-query has one attribute, this query has %d"):format(arity),
      { arity = arity })
  end
  return ScalarQuery({ query = self })
end

--- Returns the predicate `EXISTS (self)`; `negation()` gives `NOT EXISTS`.
--- Complexity: time O(1), space O(1)
---@return hecate.query.Expression exists  an `exists` node
function QueryExpression:exists() return Exists({ query = self }) end

--- Marks every query expression (a statement is not one).
QueryExpression.is_query = true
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

--- A join of two inputs on a predicate (⋈).
---@class hecate.query.Join : hecate.query.QueryExpression
---@field join_type "inner"|"left"|"right"|"full"|"cross"
---@field left hecate.query.QueryExpression
---@field right hecate.query.QueryExpression
---@field on? hecate.query.Expression  absent for `cross`
---@overload fun(fields: table): hecate.query.Join
Join = define("Join", QueryExpression, "join", { "join_type", "left", "right", "on" })

--- The union (∪) of two queries.
---@class hecate.query.Union : hecate.query.QueryExpression
---@field left hecate.query.QueryExpression
---@field right hecate.query.QueryExpression
---@field all boolean  keeps duplicates
---@overload fun(fields: table): hecate.query.Union
Union = define("Union", QueryExpression, "union", { "left", "right", "all" })

--- The intersection (∩) of two queries.
---@class hecate.query.Intersection : hecate.query.QueryExpression
---@field left hecate.query.QueryExpression
---@field right hecate.query.QueryExpression
---@field all boolean  keeps duplicates
---@overload fun(fields: table): hecate.query.Intersection
Intersection = define("Intersection", QueryExpression, "intersection", { "left", "right", "all" })

--- The difference of two queries.
---@class hecate.query.Difference : hecate.query.QueryExpression
---@field left hecate.query.QueryExpression
---@field right hecate.query.QueryExpression
---@field all boolean  keeps duplicates
---@overload fun(fields: table): hecate.query.Difference
Difference = define("Difference", QueryExpression, "difference", { "left", "right", "all" })

--- `input` grouped by `keys` (SQL `GROUP BY`).
---@class hecate.query.Grouping : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field keys hecate.query.NodeList  non-empty value expressions
---@overload fun(fields: table): hecate.query.Grouping
Grouping = define("Grouping", QueryExpression, "grouping", { "input", "keys" })

--- The groups of `input` that satisfy `predicate` (SQL `HAVING`).
---@class hecate.query.Having : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression  a grouping or a having
---@field predicate hecate.query.Expression
---@overload fun(fields: table): hecate.query.Having
Having = define("Having", QueryExpression, "having", { "input", "predicate" })

--- A query named `alias` (rename, ρ): a derived table, made by `query.relation(query, { alias = ... })`.
---@class hecate.query.RenamedQuery : hecate.query.QueryExpression
---@field input hecate.query.QueryExpression
---@field alias string
---@overload fun(fields: table): hecate.query.RenamedQuery
RenamedQuery = define("RenamedQuery", QueryExpression, "renamed_query", { "input", "alias" })

--- A query used as a value: a scalar sub-query.
---@class hecate.query.ScalarQuery : hecate.query.Expression
---@field query hecate.query.QueryExpression
---@overload fun(fields: table): hecate.query.ScalarQuery
ScalarQuery = define("ScalarQuery", Expression, "scalar_query", { "query" })

--- The predicate `EXISTS (query)`.
---@class hecate.query.Exists : hecate.query.Expression
---@field query hecate.query.QueryExpression
---@overload fun(fields: table): hecate.query.Exists
Exists = define("Exists", Expression, "exists", { "query" })

for _, class in ipairs({ Selection, Projection, Ordering, Limit, Offset, Distinct, Join, Union, Intersection, Difference,
  Grouping, Having, RenamedQuery, ScalarQuery, Exists }) do
  core.finalise(class)
end

-- Relation ---------------------------------------------------------------------------------------------------------

--- A named relation of the database, possibly renamed (aliased): the tree node behind a relation namespace. It has no
--- attribute field and no builder of attributes: `query.relation` returns the namespace that reads the attributes, and
--- `query.from` the query over this node. Its class is `query.nodes.Relation`.
---@class hecate.query.Relation : hecate.query.QueryExpression
---@field name string  the name of the relation in the database
---@field database_schema? string  the database schema that holds it (never "schema" alone: `hecate.schema` is another thing)
---@field alias? string  the name it is renamed to (ρ), which qualifies its attributes
---@field attribute_names hecate.query.NodeList  the declared attribute names, in order (empty: the namespace is open)
---@overload fun(fields: table): hecate.query.Relation
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local Relation = core.value_class("Relation", QueryExpression)
--- The node kind.
Relation.kind = "relation"
--- The fields of the node, in walk order.
Relation.field_names = { "name", "database_schema", "alias", "attribute_names" }
node.register("Relation", Relation --[[@as table]], "relation")
core.finalise(Relation)

--- The attributes of a relation or of a derived table, and nothing else: reading any string key returns the attribute of that
--- name (the same value every time), writing raises, and it has no member, method or reserved name, so `author.name`,
--- `author.kind` and `author.limit` are attributes; a name that is a Lua keyword is read with `author["end"]`. It is not a
--- tree node: `query.from(namespace)` gives the query over its node. When it was made with `attribute_names` it is closed
--- (an attribute that is not declared raises `InvalidNameError` `unknown_attribute`), otherwise it is open.
---@class hecate.query.RelationNamespace
---@field [string] hecate.query.Attribute

--- Reads the `attribute_names` option: a non-empty array of distinct names.
local function declared_names(operation, value)
  if type(value) ~= "table" or core.is_instance_of(value, Node) or node.namespace_node(value) ~= nil then
    invalid(operation, "invalid_operand", "attribute_names must be an array of names, got " .. type(value))
  end
  local count = node.sequence_length(operation, value, "attribute_names")
  if count == 0 then invalid(operation, "empty_list", "attribute_names names at least one attribute (omit it for an open namespace)") end
  local names, seen = {}, {}
  for index = 1, count do
    local attribute_name = value[index]
    check_name(operation, "attribute name", attribute_name)
    if seen[attribute_name] then
      invalid_name(operation, "duplicate_name", ("attribute %q is declared twice"):format(attribute_name),
        { value = attribute_name })
    end
    seen[attribute_name] = true
    names[index] = attribute_name
  end
  return names
end

--- Options of `query.relation`.
---@class hecate.query.RelationOptions
---@field alias? string  the name the relation is renamed to (ρ), which qualifies its attributes; required for a derived table
---@field database_schema? string  the database schema that holds the relation (not for a derived table)
---@field attribute_names? string[]  the attributes of the relation: the namespace is then closed

--- Returns the attribute namespace of the relation `name`, or of the derived table made of a query (`relation(query,
--- { alias = "x" })`; the alias is required, `unnamed_input`). The namespace holds only attributes (see
--- `hecate.query.RelationNamespace`); `query.from(namespace)` starts a query over it, and every place that takes a relation
--- (a join input, the target of a statement, a sub-query) takes the namespace. The qualifier of its attributes is the alias,
--- else the name.
---
--- Raises `hecate.query.InvalidNameError` for a name that is not valid or a duplicated attribute name, and
--- `hecate.query.InvalidExpressionError` (`unknown_option`, `invalid_operand`, `empty_list`, `not_a_query`, `unnamed_input`).
--- Complexity: time O(n), space O(n)
--- n number of declared attribute names
---@param subject string|hecate.query.QueryExpression  the name of the relation, or a query (a derived table)
---@param options? hecate.query.RelationOptions
---@return hecate.query.RelationNamespace namespace
function public.relation(subject, options)
  local operation = "query.relation"
  options = read_options(operation, options, { alias = true, database_schema = true, attribute_names = true, attribute_types = true })
  local alias
  if options.alias ~= nil then alias = check_name(operation, "alias", options.alias) end
  local declared
  if options.attribute_names ~= nil then declared = declared_names(operation, options.attribute_names) end
  local types
  if options.attribute_types ~= nil then
    if type(options.attribute_types) ~= "table" then invalid(operation, "invalid_operand", "attribute_types must be a table") end
    local known = {}
    for _, name in ipairs(declared or {}) do known[name] = true end
    types = {}
    for name, value in pairs(options.attribute_types) do
      check_name(operation, "attribute name", name)
      if not core.is_instance_of(value, data_type.DataType) then
        invalid(operation, "invalid_operand", "attribute_types holds data types (query.definition.types)")
      end
      if declared ~= nil and not known[name] then
        invalid_name(operation, "unknown_attribute", "attribute_types names an attribute that attribute_names does not declare")
      end
      types[name] = value
    end
  end
  if type(subject) == "table" and (node.namespace_node(subject) ~= nil or core.is_instance_of(subject, Node)) then
    if node.namespace_node(subject) ~= nil then
      invalid(operation, "not_a_query", "a relation namespace is not a query: use query.from(namespace) to start one")
    end
    local input = check_query(operation, "the subject", subject)
    if alias == nil then
      invalid(operation, "unnamed_input", "a derived table needs an alias: relation(query, { alias = ... })")
    end
    if options.database_schema ~= nil then
      invalid(operation, "invalid_operand", "a derived table has no database schema")
    end
    return relation_namespace.make(alias, RenamedQuery({ input = input, alias = alias }), declared, types)
  end
  check_name(operation, "name", subject)
  local database_schema
  if options.database_schema ~= nil then
    database_schema = check_name(operation, "database_schema", options.database_schema)
  end
  local tree = Relation({
    name = subject --[[@as string]], database_schema = database_schema, alias = alias, attribute_names = NodeList(declared or {}),
  })
  return relation_namespace.make(alias or (subject --[[@as string]]), tree, declared, types)
end

--- Returns the query over the relation or the derived table of `namespace` (the result of `query.relation`): the start of
--- a query, to which the operators `selection`, `projection`, `join`, ... apply. A namespace has no operator itself.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`) for anything else.
--- Complexity: time O(1), space O(1)
---@param namespace hecate.query.RelationNamespace
---@return hecate.query.QueryExpression query  a `relation` node, or a `renamed_query` node for a derived table
function public.from(namespace)
  local tree = node.namespace_node(namespace)
  if tree == nil then
    local got = type(namespace)
    if core.is_instance_of(namespace, Node) then got = "a " .. (namespace --[[@as hecate.query.Node]]).kind .. " node" end
    invalid("query.from", "not_a_relation", "from takes the result of query.relation(...), got " .. got)
  end
  return tree --[[@as hecate.query.QueryExpression]]
end

-- Common table expressions -----------------------------------------------------------------------------------------

--- The definition of a common table expression: a name (and optionally attribute names) given to a query, so that the query
--- that `with` wraps can use it as a relation. It is not a relation itself: `relation()` returns the relation that names it.
---@class hecate.query.CommonTable : hecate.query.Node
---@field name string
---@field definition hecate.query.QueryExpression
---@field recursive boolean  the definition refers to itself (only the structure is recorded, nothing is evaluated)
---@field attribute_names hecate.query.NodeList  declared attribute names; non-empty when `recursive`
---@overload fun(fields: table): hecate.query.CommonTable
local CommonTable = define("CommonTable", Node, "common_table", { "name", "definition", "recursive", "attribute_names" })

--- Returns the attribute namespace of the relation that refers to this common table by name: closed over its declared
--- attributes, open when it declares none. Its node is a plain `relation`: a translator knows from `with` that the name is a
--- common table.
--- Complexity: time O(n), space O(n)
--- n number of attribute names
---@return hecate.query.RelationNamespace relation
function CommonTable:relation()
  local names = {}
  for index, attribute_name in ipairs(self.attribute_names --[[@as string[] ]]) do names[index] = attribute_name end
  return public.relation(self.name, #names > 0 and { attribute_names = names } or nil)
end
core.finalise(CommonTable)

--- Options of `query.common_table`.
---@class hecate.query.CommonTableOptions
---@field attribute_names? string[]  names of the attributes of the common table (SQL `name (a, b) AS (...)`)
---@field recursive? boolean  a recursive definition (SQL `WITH RECURSIVE`)

--- Returns the definition of the common table `name` as `definition`. For a recursive table (`options.recursive`), the attribute
--- names are required and `definition` is a function that receives the relation that refers to the table itself and returns
--- its definition, which is a `union` or a `union_all` (anchor and recursive part). The definition is a query or a relation
--- namespace. Only the structure is built.
---
--- Raises `hecate.query.InvalidNameError` for a bad name, `hecate.query.InvalidExpressionError` with `not_a_query`,
--- `missing_attribute_names`, `invalid_recursion` or `arity_mismatch`.
--- Complexity: time O(n + m), space O(n)
--- n number of attribute names
--- m number of nodes of the definition
---@param name string
---@param definition hecate.query.QueryExpression|hecate.query.RelationNamespace|fun(self_reference: hecate.query.RelationNamespace): hecate.query.QueryExpression|hecate.query.RelationNamespace
---@param options? hecate.query.CommonTableOptions
---@return hecate.query.CommonTable common_table
function public.common_table(name, definition, options)
  local operation = "query.common_table"
  check_name(operation, "name", name)
  options = read_options(operation, options, { attribute_names = true, recursive = true })
  if options.recursive ~= nil and type(options.recursive) ~= "boolean" then
    invalid(operation, "invalid_operand", "option recursive must be a boolean, got " .. type(options.recursive))
  end
  local recursive = options.recursive == true
  local reference = public.relation(name, options.attribute_names ~= nil and { attribute_names = options.attribute_names } or nil)
  local reference_node = node.namespace_node(reference) --[[@as hecate.query.Relation]]
  if recursive and #reference_node.attribute_names == 0 then
    invalid(operation, "missing_attribute_names", "a recursive common table needs attribute_names")
  end
  if type(definition) == "function" then
    if not recursive then
      invalid(operation, "not_a_query", "a function is only accepted for a recursive common table")
    end
    definition = definition(reference)
  end
  definition = check_query(operation, "definition", definition)
  if recursive and definition.kind ~= "union" then
    invalid(operation, "invalid_recursion", "the definition of a recursive common table is a union or a union_all, got a " .. definition.kind .. " node")
  end
  local arity = definition:arity()
  local declared = #reference_node.attribute_names
  if arity ~= nil and declared > 0 and arity ~= declared then
    invalid(operation, "arity_mismatch", ("the definition has %d attributes but %d names are declared"):format(arity, declared),
      { arity = arity, names = declared })
  end
  return CommonTable({ name = name, definition = definition, recursive = recursive, attribute_names = reference_node.attribute_names })
end

--- A query preceded by the common table expressions it can use (SQL `WITH`).
---@class hecate.query.With : hecate.query.QueryExpression
---@field definitions hecate.query.NodeList  non-empty `common_table` nodes, in order
---@field body hecate.query.QueryExpression
---@overload fun(fields: table): hecate.query.With
local With = define("With", QueryExpression, "with", { "definitions", "body" })
core.finalise(With)

--- Returns `body` preceded by the common table expressions `definitions` (SQL `WITH`). The body (and the later definitions)
--- use a common table through `common_table:relation()`, which is a relation namespace.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `not_a_query`) or
--- `hecate.query.InvalidNameError` (`duplicate_name`).
--- Complexity: time O(n), space O(n)
--- n number of definitions
---@param definitions hecate.query.CommonTable[]  at least one
---@param body hecate.query.QueryExpression|hecate.query.RelationNamespace
---@return hecate.query.With with  a `with` node
function public.with(definitions, body)
  local operation = "query.with"
  if type(definitions) ~= "table" or core.is_instance_of(definitions, Node) then
    invalid(operation, "invalid_operand", "definitions must be an array of common tables, got " .. type(definitions))
  end
  local count = node.sequence_length(operation, definitions, "definitions")
  if count == 0 then invalid(operation, "empty_list", "at least one common table is required") end
  local list, seen = {}, {}
  for index = 1, count do
    local definition = definitions[index]
    if not core.is_instance_of(definition, CommonTable) then
      invalid(operation, "invalid_operand", ("definition %d must be a common table (query.common_table)"):format(index))
    end
    if seen[definition.name] then
      invalid_name(operation, "duplicate_name", ("the common table %q is defined twice"):format(definition.name), { value = definition.name })
    end
    seen[definition.name] = true
    list[index] = definition
  end
  body = check_query(operation, "body", body)
  return With({ definitions = NodeList(list), body = body })
end

M.QueryExpression = QueryExpression
M.check_query = check_query
M.CommonTable = CommonTable
M.Relation = Relation
return M
