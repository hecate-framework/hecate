-- Aggregate expressions (SQL set functions): `count`, `count_distinct`, `sum`, `average`, `minimum`, `maximum`. They are
-- expressions, so they can be projected, renamed, ordered and compared in a `having`.
global <const> require

local core = require("hecate.core")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")

local define = node.define
local Expression = expression.Expression
local invalid = expression.invalid

--- The public constructors of this file, completed into `hecate.query` by `init.lua`.
---@class hecate.query
local public = {}

--- An aggregate: a value computed over the tuples of a group (or of the whole input without grouping). `count()` without an
--- operand counts the tuples (SQL `COUNT(*)`). The operand of an aggregate is never an aggregate.
---@class hecate.query.Aggregate : hecate.query.Expression
---@field operator "count"|"count_distinct"|"sum"|"average"|"minimum"|"maximum"
---@field operand? hecate.query.Expression  absent only for `count()`
---@overload fun(fields: table): hecate.query.Aggregate
local Aggregate = define("Aggregate", Expression, "aggregate", { "operator", "operand" })
core.finalise(Aggregate)

local function build(operation, operator, operand, required)
  if operand == nil and not required then return Aggregate({ operator = operator }) end
  local coerced = expression.coerce(operation, operand, "operand", false)
  if node.find_kind(coerced, "aggregate") then
    invalid(operation, "nested_aggregate", "operand contains an aggregate: an aggregate cannot be applied to an aggregate")
  end
  return Aggregate({ operator = operator, operand = coerced })
end

--- Returns `COUNT(*)` without an operand, or `COUNT(operand)` (the tuples where `operand` is not NULL).
---
--- Raises `hecate.query.InvalidExpressionError` when the operand is an aggregate (`nested_aggregate`) or not an expression.
--- Complexity: time O(n), space O(1)
--- n number of nodes of `operand` (0 without operand)
---@param operand? hecate.query.Expression|boolean|number|string
---@return hecate.query.Aggregate aggregate  an `aggregate` node, operator `count`
function public.count(operand) return build("query.count", "count", operand, false) end

--- Returns `COUNT(DISTINCT operand)`.
--- Complexity: time O(n), space O(1)
--- n number of nodes of `operand` (0 without operand)
---@param operand hecate.query.Expression|boolean|number|string
---@return hecate.query.Aggregate aggregate  an `aggregate` node, operator `count_distinct`
function public.count_distinct(operand) return build("query.count_distinct", "count_distinct", operand, true) end

--- Returns `SUM(operand)`.
--- Complexity: time O(n), space O(1)
--- n number of nodes of `operand` (0 without operand)
---@param operand hecate.query.Expression|boolean|number|string
---@return hecate.query.Aggregate aggregate  an `aggregate` node, operator `sum`
function public.sum(operand) return build("query.sum", "sum", operand, true) end

--- Returns `AVG(operand)`.
--- Complexity: time O(n), space O(1)
--- n number of nodes of `operand` (0 without operand)
---@param operand hecate.query.Expression|boolean|number|string
---@return hecate.query.Aggregate aggregate  an `aggregate` node, operator `average`
function public.average(operand) return build("query.average", "average", operand, true) end

--- Returns `MIN(operand)`.
--- Complexity: time O(n), space O(1)
--- n number of nodes of `operand` (0 without operand)
---@param operand hecate.query.Expression|boolean|number|string
---@return hecate.query.Aggregate aggregate  an `aggregate` node, operator `minimum`
function public.minimum(operand) return build("query.minimum", "minimum", operand, true) end

--- Returns `MAX(operand)`.
--- Complexity: time O(n), space O(1)
--- n number of nodes of `operand` (0 without operand)
---@param operand hecate.query.Expression|boolean|number|string
---@return hecate.query.Aggregate aggregate  an `aggregate` node, operator `maximum`
function public.maximum(operand) return build("query.maximum", "maximum", operand, true) end

return { Aggregate = Aggregate, public = public }
