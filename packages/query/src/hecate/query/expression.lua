-- Expressions: attributes, bound parameters, NULL, predicates, arithmetic, raw fragments, order keys. Every builder
-- returns a new immutable node; a literal operand is never interpolated, it becomes a `parameter` node.
global <const> require, type, ipairs, pairs, error, math, tostring, select, table, utf8

local core = require("hecate.core")
local errors = require("hecate.query.errors")
local node = require("hecate.query.node")

local Node, NodeList, define = node.Node, node.NodeList, node.define
local InvalidExpressionError, InvalidNameError = errors.InvalidExpressionError, errors.InvalidNameError

--- The public constructors of this file, completed into `hecate.query` by `init.lua`.
---@class hecate.query
local public = {}

--- What the other files of the package use: the classes and the helpers; not public.
---@class hecate.query.ExpressionInternals
---@field [string] any  the classes and helpers, and `public`, the table of public builders
local M = { public = public }

--- Raises an `InvalidExpressionError`; `operation` is the call as the caller wrote it (`query.Expression.equals`).
local function invalid(operation, reason, message, context)
  context = context or {}
  context.reason = reason
  context.operation = operation
  error(InvalidExpressionError(operation .. ": " .. message, { context = context }))
end

--- Raises a `QueryStateError` (a `hecate.core.StateError`): the statement is not in a state that allows `operation`.
local function state_error(operation, reason, message, context)
  context = context or {}
  context.reason = reason
  context.operation = operation
  error(errors.QueryStateError(operation .. ": " .. message, { context = context }))
end

--- Raises an `InvalidNameError`.
local function invalid_name(operation, reason, message, context)
  context = context or {}
  context.reason = reason
  context.operation = operation
  error(InvalidNameError(operation .. ": " .. message, { context = context }))
end

--- The longest name, in bytes: 128 is the identifier limit of SQL Server and the largest of the four dialects' limits that
--- a portable name must respect (PostgreSQL stops at 63 and MySQL at 64: a translator or the database refuses what they
--- cannot hold); a longer name is refused here.
local MAX_NAME <const> = 128

--- Checks that `value` is a name: a non-empty string of at most 128 bytes, valid UTF-8, without control character (below
--- 0x20, 0x7F: this includes NUL and the line breaks). Every name of the package goes through here. The message never echoes
--- an over-long name. A translator still quotes every identifier it writes and doubles the quote character: this check
--- keeps hostile bytes out of the tree, it does not make a name safe to paste into a statement.
--- Complexity: time O(1), space O(1)
---@param operation string
---@param what string  what the name is, for the message
---@param value any
---@return string value
function M.check_name(operation, what, value)
  if type(value) ~= "string" then
    invalid_name(operation, "invalid_name", ("%s must be a non-empty string, got %s"):format(what, type(value)), { value = node.type_name(value) })
  end
  ---@cast value string
  if value == "" then
    invalid_name(operation, "invalid_name", what .. " must be a non-empty string, got an empty string", { value = "a string" })
  end
  if #value > MAX_NAME then
    invalid_name(operation, "invalid_name", ("%s must be at most %d bytes, got %d bytes"):format(what, MAX_NAME, #value),
      { length = #value })
  end
  if value:find("[\0-\31\127]") then
    invalid_name(operation, "invalid_name", ("%s must not contain a control character, got %s"):format(what, node.quote(value, 32)),
      { value = node.quote(value, 32) })
  end
  if not utf8.len(value) then
    invalid_name(operation, "invalid_name", ("%s must be valid UTF-8, got %s"):format(what, node.quote(value, 32)),
      { value = node.quote(value, 32) })
  end
  return value
end

--- Reads `options`: a table of the `known` keys only (a set); anything else is `unknown_option`, so that a misspelt option is
--- not silently ignored.
--- Complexity: time O(n + m log m), space O(1)
--- n number of keys of `options`
--- m number of keys of `known`
---@param operation string
---@param options any
---@param known table<string, true>
---@return table options  `{}` when `options` is `nil`
function M.read_options(operation, options, known)
  if options == nil then return {} end
  if type(options) ~= "table" or core.is_instance_of(options, Node) then
    invalid(operation, "invalid_operand", "options must be a table, got " .. type(options))
  end
  -- The smallest unknown key (as shown) is the one reported, so that the error does not depend on the order of `pairs`.
  local unknown
  for key in pairs(options) do
    if not known[key] then
      local shown = node.show(key)
      if unknown == nil or shown < unknown then unknown = shown end
    end
  end
  if unknown ~= nil then
    local names = {}
    for name in pairs(known) do names[#names + 1] = name end
    table.sort(names)
    invalid(operation, "unknown_option", ("unknown option %s (known: %s)"):format(unknown, table.concat(names, ", ")),
      { option = unknown })
  end
  return options
end

--- The longest text of a raw fragment or a raw definition, in bytes.
local MAX_TEXT <const> = 65536

--- Checks the text of a raw fragment or of a raw definition: a non-empty string of valid UTF-8, without NUL, of at most 65536
--- bytes (`invalid_text`). The text is the caller's responsibility; this keeps hostile bytes and a huge text out of the tree.
--- Complexity: time O(n), space O(1)
--- n number of bytes of `text`
---@param operation string
---@param text any
function M.check_text(operation, text)
  if type(text) ~= "string" then
    invalid(operation, "invalid_text", "text must be a non-empty string, got " .. type(text))
  end
  ---@cast text string
  if text == "" then invalid(operation, "invalid_text", "text must be a non-empty string, got an empty string") end
  if #text > MAX_TEXT then
    invalid(operation, "invalid_text", ("text must be at most %d bytes, got %d bytes"):format(MAX_TEXT, #text), { length = #text })
  end
  if text:find("\0", 1, true) then
    invalid(operation, "invalid_text", "text must not contain NUL")
  end
  if not utf8.len(text) then
    invalid(operation, "invalid_text", "text must be valid UTF-8")
  end
end

--- An expression: a node that denotes a value (an attribute, a literal, a predicate, a computation). It has the builders of
--- predicates, arithmetic, order keys and rename; none of them changes the expression, each returns a new one.
---@class hecate.query.Expression : hecate.query.Node
---@overload fun(fields: table): hecate.query.Expression
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local Expression = core.value_class("Expression", Node)

local Parameter, Null, Comparison, Arithmetic, IsNull, Between, InList, Like, Conjunction, Disjunction, Negation, Raw
local OrderKey, Rename, InQuery, Constant

local function is_expression(value) return core.is_instance_of(value, Expression) end

--- A value of a data type that no Lua type can hold (a date, a decimal, an array), accepted wherever a literal is and bound as
--- a parameter. `query` does not define any: `hecate.sql` does (`sql.Date`, `sql.Decimal`, ...). It must be an immutable
--- value object. `data_type_kind` names the kind of the portable data type it is a value of (`"date_type"`).
---@class hecate.query.TypedValue
--- The kind of the data type. The bound is that of the value classes of `hecate.sql`; another implementation states its own.
--- Complexity: time O(1), space O(1)
---@field data_type_kind fun(self: hecate.query.TypedValue): string
local TypedValue = core.interface("TypedValue", { "data_type_kind" })

--- Whether `value` is an instance of a class that implements `TypedValue`.
local function is_typed_value(value)
  if type(value) ~= "table" then return false end
  local class = core.class_of(value)
  return class ~= nil and core.implements(class, TypedValue)
end

--- The declared data type of the attributes of a typed namespace (`query.relation(..., { attribute_types = ... })`). The
--- tree does not hold it: it only serves the checks of the builders.
local attribute_types = core.weak_table("k")

--- The data type kinds whose operands the builders check.
local CHECKED <const> = { boolean_type = true, date_type = true, timestamp_type = true, decimal_type = true, uuid_type = true, array_type = true }

--- Refuses a literal compared with `attribute` that is not a value of the declared type of the attribute. An integer is an
--- exact value of a decimal type. The message never echoes the value.
local function check_type(operation, attribute, operand)
  local declared = attribute_types[attribute]
  if declared == nil or operand.kind ~= "parameter" or not CHECKED[declared.kind] then return end
  local value = operand.value
  if declared.kind == "decimal_type" and math.type(value) == "integer" then return end
  local kind
  if type(value) == "boolean" then
    kind = "boolean_type"
  elseif is_typed_value(value) then
    kind = value:data_type_kind()
  end
  if kind ~= declared.kind then
    invalid(operation, "type_mismatch", ("the attribute %s is of %s: the operand is %s"):format(
      node.quote(attribute.name, 32), declared.kind, kind or node.type_name(value)), { attribute = attribute.name })
  end
end

--- Turns a literal into a `parameter` node; an expression stays itself.
---@param operation string
---@param value any
---@param what string  the name of the operand in the message
---@param allow_null? boolean  `true` where the NULL node is acceptable (a projection, never an operator)
---@return hecate.query.Expression
local function coerce(operation, value, what, allow_null)
  local kind = type(value)
  if kind == "nil" then
    invalid(operation, "missing_operand", what .. " is nil: use is_null() or query.null to name NULL", { operand = what })
  elseif kind == "boolean" or kind == "string" then
    return Parameter({ value = value })
  elseif kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      invalid(operation, "non_finite_number", ("%s is %s: expected a finite number"):format(what, tostring(value)),
        { operand = what })
    end
    return Parameter({ value = value })
  elseif kind == "table" and is_expression(value) then
    local expression = value --[[@as hecate.query.Expression]]
    if expression.kind == "null" and not allow_null then
      invalid(operation, "null_operand", what .. " is query.null: NULL never compares equal to anything, use is_null()",
        { operand = what })
    end
    if expression.kind == "order_key" then
      invalid(operation, "invalid_operand", what .. " is an order key: expected a value expression", { operand = what })
    end
    return expression
  end
  if kind == "table" and is_typed_value(value) then return Parameter({ value = value }) end
  if node.namespace_node(value) ~= nil then
    invalid(operation, "invalid_operand",
      what .. " is a relation namespace, not a value: read one of its attributes (relation.name)", { operand = what })
  end
  if core.is_instance_of(value, Node) then kind = "a " .. (value --[[@as hecate.query.Node]]).kind .. " node" end
  invalid(operation, "invalid_operand",
    ("%s must be an expression, a boolean, a number or a string, got %s"):format(what, kind), { operand = what })
  error("unreachable")
end

local PREDICATE_KINDS <const> = {
  comparison = true, is_null = true, between = true, in_list = true, like = true, conjunction = true, disjunction = true,
  negation = true, raw = true, attribute = true, exists = true, in_query = true,
}

--- Turns an operand of a boolean connective or a selection into a predicate.
---@param operation string
---@param value any
---@param what string
---@return hecate.query.Expression
local function coerce_predicate(operation, value, what)
  if type(value) == "boolean" then return Parameter({ value = value }) end
  local expression = coerce(operation, value, what, true)
  if PREDICATE_KINDS[expression.kind] or ((expression.kind == "parameter" or expression.kind == "constant") and type((expression --[[@as hecate.query.Parameter]]).value) == "boolean") then
    return expression
  end
  invalid(operation, "not_a_predicate",
    ("%s must be a predicate (a comparison, a connective, is_null, between, in_list, like, a boolean attribute or a raw fragment), got a %s node")
      :format(what, expression.kind), { operand = what, kind = expression.kind })
  error("unreachable")
end
M.coerce_predicate = coerce_predicate

--- Collects variadic or array operands into a non-empty array of coerced expressions.
local function coerce_all(operation, count, convert, ...)
  if count == 0 then invalid(operation, "empty_list", "at least one operand is required") end
  node.check_count(operation, count)
  node.argument_count(operation, "operand", ...)
  local values, list = { ... }, {}
  for index = 1, count do list[index] = convert(operation, values[index], "operand " .. index) end
  return list
end

local function convert_value(operation, value, what) return coerce(operation, value, what, false) end

-- Comparison -------------------------------------------------------------------------------------------------------

--- Checks the receiver of an operator: an order key takes part in an ordering only, and NULL is never an operand of a
--- comparison or of a computation (`null_allowed` where it may be: `is_null`, `rename`, an order key).
---@param self hecate.query.Expression
---@param operation string
---@param null_allowed? boolean
---@return hecate.query.Expression self
local function receiver(self, operation, null_allowed)
  if self.kind == "order_key" then
    invalid(operation, "invalid_operand", "the expression is an order key: expected a value expression", { operand = "self" })
  end
  if self.kind == "null" and not null_allowed then
    invalid(operation, "null_operand", "the expression is query.null: NULL never compares equal to anything, use is_null()",
      { operand = "self" })
  end
  return self
end

local OPERATORS <const> = {
  equals = "equals", not_equals = "not_equals", less_than = "less_than", less_than_or_equal = "less_than_or_equal",
  greater_than = "greater_than", greater_than_or_equal = "greater_than_or_equal",
}

local function compare(self, name, other)
  local operation = "query.Expression." .. name
  local left, right = receiver(self, operation), coerce(operation, other, "operand", false)
  check_type(operation, left, right)
  check_type(operation, right, left)
  return Comparison({ operator = OPERATORS[name], left = left, right = right })
end

--- Returns `self = other` (SQL `=`). `other` is an expression or a literal, bound as a parameter. Compare with NULL through `is_null`.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression comparison  a `comparison` node, operator `equals`
function Expression:equals(other) return compare(self, "equals", other) end

--- Returns `self <> other`.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression comparison  a `comparison` node, operator `not_equals`
function Expression:not_equals(other) return compare(self, "not_equals", other) end

--- Returns `self < other`.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression comparison  a `comparison` node, operator `less_than`
function Expression:less_than(other) return compare(self, "less_than", other) end

--- Returns `self <= other`.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression comparison  a `comparison` node, operator `less_than_or_equal`
function Expression:less_than_or_equal(other) return compare(self, "less_than_or_equal", other) end

--- Returns `self > other`.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression comparison  a `comparison` node, operator `greater_than`
function Expression:greater_than(other) return compare(self, "greater_than", other) end

--- Returns `self >= other`.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression comparison  a `comparison` node, operator `greater_than_or_equal`
function Expression:greater_than_or_equal(other) return compare(self, "greater_than_or_equal", other) end

--- Returns `self IS NULL`.
--- Complexity: time O(1), space O(1)
---@return hecate.query.Expression is_null  an `is_null` node, `negated` false
function Expression:is_null()
  return IsNull({ operand = receiver(self, "query.Expression.is_null", true), negated = false })
end

--- Returns `self IS NOT NULL`.
--- Complexity: time O(1), space O(1)
---@return hecate.query.Expression is_null  an `is_null` node, `negated` true
function Expression:is_not_null()
  return IsNull({ operand = receiver(self, "query.Expression.is_not_null", true), negated = true })
end

--- Returns `self BETWEEN low AND high` (bounds included).
--- Complexity: time O(1), space O(1)
---@param low hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@param high hecate.query.Expression|hecate.query.TypedValue|boolean|number|string
---@return hecate.query.Expression between
function Expression:between(low, high)
  local operation = "query.Expression.between"
  receiver(self, operation)
  local lower, upper = coerce(operation, low, "low bound", false), coerce(operation, high, "high bound", false)
  check_type(operation, self, lower)
  check_type(operation, self, upper)
  return Between({ operand = self, low = lower, high = upper })
end

--- Returns `self IN (items)`. `items` is a non-empty array, copied; each item is bound as a parameter.
--- Complexity: time O(n), space O(n)
--- n number of items
---@param items (hecate.query.Expression|hecate.query.TypedValue|boolean|number|string)[]
---@return hecate.query.Expression in_list
function Expression:in_list(items)
  local operation = "query.Expression.in_list"
  receiver(self, operation)
  if type(items) ~= "table" or core.is_instance_of(items, Node) then
    invalid(operation, "invalid_operand", "items must be an array, got " .. type(items))
  end
  local count = node.sequence_length(operation, items, "items")
  local list = coerce_all(operation, count, convert_value, table.unpack(items, 1, count))
  for _, item in ipairs(list) do check_type(operation, self, item) end
  return InList({ operand = self, items = NodeList(list) })
end

--- Returns `self IN (query)`: true when the value of `self` is one of the tuples of `query`, a query of one attribute
--- (SQL `IN (subquery)`; `negation()` gives `NOT IN`). `query` is a query, or a relation namespace (`query.relation(...)`)
--- for the whole relation. Raises `hecate.query.InvalidExpressionError` when `query` is not a query (`not_a_query`) or has a
--- known arity other than 1 (`arity_mismatch`).
--- Complexity: time O(n), space O(1)
--- n number of nodes of `query`
---@param query hecate.query.QueryExpression|hecate.query.RelationNamespace
---@return hecate.query.Expression in_query  an `in_query` node
function Expression:in_query(query)
  local operation = "query.Expression.in_query"
  receiver(self, operation)
  query = node.namespace_node(query) or query --[[@as hecate.query.QueryExpression]]
  if not (core.is_instance_of(query, Node) and (query --[[@as hecate.query.Node]]).is_query == true) then
    invalid(operation, "not_a_query", "query must be a query, got " .. (is_expression(query) and "an expression" or type(query)))
  end
  local arity = (query --[[@as hecate.query.QueryExpression]]):arity()
  if arity ~= nil and arity ~= 1 then
    invalid(operation, "arity_mismatch", ("query must have one attribute, it has %d"):format(arity), { arity = arity })
  end
  return InQuery({ operand = self, query = query })
end

--- Returns `self LIKE pattern [ESCAPE escape]`. The pattern is bound as a parameter.
--- Complexity: time O(1), space O(1)
---@param pattern hecate.query.Expression|string
---@param escape? string  the escape character of `%` and `_`: one ASCII character that is not a control character; a translator writes it inline, escaped
---@return hecate.query.Expression like
function Expression:like(pattern, escape)
  local operation = "query.Expression.like"
  receiver(self, operation)
  if escape ~= nil and (type(escape) ~= "string" or not escape:find("^[\32-\126]$")) then
    invalid(operation, "invalid_operand", "escape must be one ASCII character that is not a control character, got " ..
      node.type_name(escape))
  end
  return Like({ operand = self, pattern = coerce(operation, pattern, "pattern", false), escape = escape })
end

--- Returns `self AND other ...`: a `conjunction` of this predicate and the others.
--- Complexity: time O(n), space O(n)
--- n number of further predicates
---@param ... hecate.query.Expression|boolean  further predicates
---@return hecate.query.Expression conjunction
function Expression:conjunction(...)
  local operation = "query.Expression.conjunction"
  return Conjunction({ operands = NodeList(coerce_all(operation, select("#", ...) + 1, coerce_predicate, self, ...)) })
end

--- Returns `self OR other ...`: a `disjunction` of this predicate and the others.
--- Complexity: time O(n), space O(n)
--- n number of further predicates
---@param ... hecate.query.Expression|boolean  further predicates
---@return hecate.query.Expression disjunction
function Expression:disjunction(...)
  local operation = "query.Expression.disjunction"
  return Disjunction({ operands = NodeList(coerce_all(operation, select("#", ...) + 1, coerce_predicate, self, ...)) })
end

--- Returns `NOT self`.
--- Complexity: time O(1), space O(1)
---@return hecate.query.Expression negation
function Expression:negation()
  return Negation({ operand = coerce_predicate("query.Expression.negation", self, "operand") })
end

local function calculate(self, name, other)
  local operation = "query.Expression." .. name
  return Arithmetic({ operator = name, left = receiver(self, operation), right = coerce(operation, other, "operand", false) })
end

--- Returns `self +` `other` (operator `plus`).
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|number|string
---@return hecate.query.Expression arithmetic
function Expression:plus(other) return calculate(self, "plus", other) end

--- Returns `self -` `other` (operator `minus`).
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|number|string
---@return hecate.query.Expression arithmetic
function Expression:minus(other) return calculate(self, "minus", other) end

--- Returns `self *` `other` (operator `times`).
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|number|string
---@return hecate.query.Expression arithmetic
function Expression:times(other) return calculate(self, "times", other) end

--- Returns `self / other` (operator `divided_by`); the rounding of the division of two integers belongs to the dialect.
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|number|string
---@return hecate.query.Expression arithmetic
function Expression:divided_by(other) return calculate(self, "divided_by", other) end

--- Returns `self %` `other` (operator `modulo`).
--- Complexity: time O(1), space O(1)
---@param other hecate.query.Expression|number|string
---@return hecate.query.Expression arithmetic
function Expression:modulo(other) return calculate(self, "modulo", other) end

local function sort(self, direction, nulls)
  local operation = "query.Expression." .. direction
  if nulls ~= nil and nulls ~= "first" and nulls ~= "last" then
    invalid(operation, "invalid_nulls_order", ("nulls must be \"first\", \"last\" or nil, got %s"):format(node.type_name(nulls)))
  end
  return OrderKey({ operand = receiver(self, operation, true), direction = direction, nulls = nulls })
end

--- Returns an ascending order key. `nulls` is `"first"`, `"last"` or `nil` (the dialect's own placement).
--- Complexity: time O(1), space O(1)
---@param nulls? "first"|"last"
---@return hecate.query.Expression order_key
function Expression:ascending(nulls) return sort(self, "ascending", nulls) end

--- Returns a descending order key. `nulls` is `"first"`, `"last"` or `nil` (the dialect's own placement).
--- Complexity: time O(1), space O(1)
---@param nulls? "first"|"last"
---@return hecate.query.Expression order_key
function Expression:descending(nulls) return sort(self, "descending", nulls) end

--- Names the value of this expression in the output (relational algebra rename, ρ; SQL `AS`).
--- Complexity: time O(1), space O(1)
---@param name string  the output attribute name
---@return hecate.query.Expression rename
function Expression:rename(name)
  receiver(self, "query.Expression.rename", true)
  M.check_name("query.Expression.rename", "name", name)
  return Rename({ operand = self, name = name })
end

core.finalise(Expression)

-- Node kinds -------------------------------------------------------------------------------------------------------

--- An attribute of a relation, qualified by the alias of the relation or, without alias, by its name (`users.id`).
---@class hecate.query.Attribute : hecate.query.Expression
---@field qualifier string  the alias of the relation, or its name when it has no alias
---@field name string  the attribute name
---@overload fun(fields: { qualifier: string, name: string }): hecate.query.Attribute
local Attribute = define("Attribute", Expression, "attribute", { "qualifier", "name" })

--- A literal value bound as a parameter, never written into the text of a statement (only a definition writes a literal, as a
--- `constant`). `tostring` shows its type, not its value (`describe({ values = true })` shows it, for tests).
---@class hecate.query.Parameter : hecate.query.Expression
---@field value boolean|number|string|hecate.query.TypedValue  the value to bind
---@overload fun(fields: { value: boolean|number|string|hecate.query.TypedValue }): hecate.query.Parameter
Parameter = define("Parameter", Expression, "parameter", { "value" })

--- The NULL of the database (`query.null`); it never takes part in an operator, only in a projection and in `is_null`.
---@class hecate.query.Null : hecate.query.Expression
---@overload fun(fields: table): hecate.query.Null
Null = define("Null", Expression, "null", {})

--- A comparison of two expressions.
---@class hecate.query.Comparison : hecate.query.Expression
---@field operator "equals"|"not_equals"|"less_than"|"less_than_or_equal"|"greater_than"|"greater_than_or_equal"
---@field left hecate.query.Expression
---@field right hecate.query.Expression
---@overload fun(fields: table): hecate.query.Comparison
Comparison = define("Comparison", Expression, "comparison", { "operator", "left", "right" })

--- An arithmetic operation.
---@class hecate.query.Arithmetic : hecate.query.Expression
---@field operator "plus"|"minus"|"times"|"divided_by"|"modulo"
---@field left hecate.query.Expression
---@field right hecate.query.Expression
---@overload fun(fields: table): hecate.query.Arithmetic
Arithmetic = define("Arithmetic", Expression, "arithmetic", { "operator", "left", "right" })

--- `operand IS NULL`, or `IS NOT NULL` when `negated`.
---@class hecate.query.IsNull : hecate.query.Expression
---@field operand hecate.query.Expression
---@field negated boolean
---@overload fun(fields: table): hecate.query.IsNull
IsNull = define("IsNull", Expression, "is_null", { "operand", "negated" })

--- `operand BETWEEN low AND high`.
---@class hecate.query.Between : hecate.query.Expression
---@field operand hecate.query.Expression
---@field low hecate.query.Expression
---@field high hecate.query.Expression
---@overload fun(fields: table): hecate.query.Between
Between = define("Between", Expression, "between", { "operand", "low", "high" })

--- `operand IN (items)`.
---@class hecate.query.InList : hecate.query.Expression
---@field operand hecate.query.Expression
---@field items hecate.query.NodeList  non-empty
---@overload fun(fields: table): hecate.query.InList
InList = define("InList", Expression, "in_list", { "operand", "items" })

--- `operand LIKE pattern [ESCAPE escape]`.
---@class hecate.query.Like : hecate.query.Expression
---@field operand hecate.query.Expression
---@field pattern hecate.query.Expression
---@field escape? string
---@overload fun(fields: table): hecate.query.Like
Like = define("Like", Expression, "like", { "operand", "pattern", "escape" })

--- `operand IN (query)`, a sub-query of one attribute.
---@class hecate.query.InQuery : hecate.query.Expression
---@field operand hecate.query.Expression
---@field query hecate.query.QueryExpression
---@overload fun(fields: table): hecate.query.InQuery
InQuery = define("InQuery", Expression, "in_query", { "operand", "query" })

--- `operands` joined by AND.
---@class hecate.query.Conjunction : hecate.query.Expression
---@field operands hecate.query.NodeList  non-empty predicates
---@overload fun(fields: table): hecate.query.Conjunction
Conjunction = define("Conjunction", Expression, "conjunction", { "operands" })

--- `operands` joined by OR.
---@class hecate.query.Disjunction : hecate.query.Expression
---@field operands hecate.query.NodeList  non-empty predicates
---@overload fun(fields: table): hecate.query.Disjunction
Disjunction = define("Disjunction", Expression, "disjunction", { "operands" })

--- `NOT operand`.
---@class hecate.query.Negation : hecate.query.Expression
---@field operand hecate.query.Expression
---@overload fun(fields: table): hecate.query.Negation
Negation = define("Negation", Expression, "negation", { "operand" })

--- A raw fragment: `text` in which each `?` is a placeholder for the next of `parameters` (`??` is a literal question
--- mark: a translator writes `?`, also when the fragment is the default or the check of a definition, where there is no
--- placeholder and `??` is still collapsed to `?`). The text is the caller's responsibility; the values are always bound.
---@class hecate.query.Raw : hecate.query.Expression
---@field text string
---@field parameters hecate.query.NodeList  the bound parameters, in the order of the placeholders
---@overload fun(fields: table): hecate.query.Raw
Raw = define("Raw", Expression, "raw", { "text", "parameters" })

--- An expression with a direction and a placement of NULL, for an ordering.
---@class hecate.query.OrderKey : hecate.query.Expression
---@field operand hecate.query.Expression
---@field direction "ascending"|"descending"
---@field nulls? "first"|"last"  `nil`: the dialect's own placement
---@overload fun(fields: table): hecate.query.OrderKey
OrderKey = define("OrderKey", Expression, "order_key", { "operand", "direction", "nulls" })

--- An expression named in the output (rename, ρ; SQL `AS`).
---@class hecate.query.Rename : hecate.query.Expression
---@field operand hecate.query.Expression
---@field name string
---@overload fun(fields: table): hecate.query.Rename
Rename = define("Rename", Expression, "rename", { "operand", "name" })

--- A literal written inline in a database-schema definition (a default, a check): DDL binds nothing, so the translator writes
--- the value into the text, escaped (the quote doubled, the backslash as the dialect needs it, a number in a form that does not
--- depend on the locale). Only the definition builders make it, from a `parameter`; the value is a boolean, a finite number or a
--- string of valid UTF-8 without NUL and of at most 4096 bytes. `tostring` shows its type, not its value.
---@class hecate.query.Constant : hecate.query.Expression
---@field value boolean|number|string
---@overload fun(fields: { value: boolean|number|string }): hecate.query.Constant
Constant = define("Constant", Expression, "constant", { "value" })

for _, class in ipairs({ Attribute, Constant, Parameter, Null, Comparison, Arithmetic, IsNull, Between, InList, Like, Conjunction,
  Disjunction, Negation, Raw, OrderKey, Rename, InQuery }) do
  core.finalise(class)
end

M.Expression = Expression
M.Attribute = Attribute
M.Parameter = Parameter
M.Constant = Constant
M.coerce = coerce
M.TypedValue = TypedValue
M.is_typed_value = is_typed_value
M.attribute_types = attribute_types
M.coerce_all = coerce_all
M.is_expression = is_expression
M.invalid = invalid
M.state_error = state_error
M.invalid_name = invalid_name
M.null = Null({})
public.null = M.null

-- Public constructors ----------------------------------------------------------------------------------------------

--- Returns a parameter node for a literal; an explicit form of what every builder does with a literal operand.
--- Complexity: time O(1), space O(1)
---@param value boolean|number|string|hecate.query.TypedValue
---@return hecate.query.Expression parameter
function public.parameter(value) return coerce("query.parameter", value, "value", false) end

--- Reads the predicates of `query.conjunction` and `query.disjunction`: a list (an array, read whole, a hole is refused) or
--- the predicates as arguments.
local function predicate_list(operation, ...)
  local first = ...
  if select("#", ...) == 1 and type(first) == "table" and not core.is_instance_of(first, Node)
    and node.namespace_node(first) == nil then
    local count = node.sequence_length(operation, first, "the predicates")
    return coerce_all(operation, count, coerce_predicate, table.unpack(first, 1, count))
  end
  return coerce_all(operation, select("#", ...), coerce_predicate, ...)
end

--- Returns the conjunction (AND) of a list of predicates, given as an array or as arguments; at least one. The method
--- `a:conjunction(b)` joins two.
--- Complexity: time O(n), space O(n)
--- n number of predicates
---@param ... hecate.query.Expression|boolean|(hecate.query.Expression|boolean)[]
---@return hecate.query.Expression conjunction
function public.conjunction(...)
  return Conjunction({ operands = NodeList(predicate_list("query.conjunction", ...)) })
end

--- Returns the disjunction (OR) of a list of predicates, given as an array or as arguments; at least one. The method
--- `a:disjunction(b)` joins two.
--- Complexity: time O(n), space O(n)
--- n number of predicates
---@param ... hecate.query.Expression|boolean|(hecate.query.Expression|boolean)[]
---@return hecate.query.Expression disjunction
function public.disjunction(...)
  return Disjunction({ operands = NodeList(predicate_list("query.disjunction", ...)) })
end

--- Returns a raw fragment. Every `?` of `text` is a placeholder bound to the next of `parameters` (`??` is a literal
--- question mark, collapsed to `?` by a translator, also in a default or a check of a definition); a value is never written
--- into `text`. The number of placeholders must equal `#parameters`.
---
--- Raises `hecate.query.InvalidExpressionError` for an empty text, a text with a NUL, a text that is not valid UTF-8 or longer
--- than 65536 bytes (`invalid_text`), a placeholder count that differs from the parameters, or a parameter that is not a
--- boolean, a number or a string.
--- Complexity: time O(n + m), space O(m)
--- n number of bytes of `text`
--- m number of parameters
---@param text string  the fragment, written for the dialect it will run on
---@param parameters? (boolean|number|string|hecate.query.TypedValue)[]  the values to bind, in order
---@return hecate.query.Expression raw
function public.raw(text, parameters)
  local operation = "query.raw"
  M.check_text(operation, text)
  parameters = parameters or {}
  if type(parameters) ~= "table" then invalid(operation, "invalid_operand", "parameters must be an array, got " .. type(parameters)) end
  local placeholders = 0
  local position = 1
  while true do
    local found = text:find("?", position, true)
    if not found then break end
    if text:sub(found + 1, found + 1) == "?" then position = found + 2 else
      placeholders = placeholders + 1
      position = found + 1
    end
  end
  local count = node.sequence_length(operation, parameters, "parameters")
  if placeholders ~= count then
    invalid(operation, "placeholder_mismatch", ("the text has %d placeholder(s) but %d parameter(s) are given"):format(placeholders, count),
      { placeholders = placeholders, parameters = count })
  end
  local bound = {}
  for index = 1, count do
    if type(parameters[index]) == "table" and not is_typed_value(parameters[index]) then
      invalid(operation, "invalid_operand", ("parameter %d must be a boolean, a number or a string, got a table"):format(index))
    end
    bound[index] = coerce(operation, parameters[index], "parameter " .. index, false)
  end
  return Raw({ text = text, parameters = NodeList(bound) })
end

return M
