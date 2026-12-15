-- The error classes of the query builder (ADR 0018): every one is an `ArgumentError`, because building an expression
-- with an invalid operand is a programmer error.
global <const> require

local core = require("hecate.core")

--- An operand or an argument that cannot take part in an expression. `context.reason` is the stable identifier:
--- `missing_operand` (a Lua `nil`: NULL is written `query.null` or `is_null`), `invalid_operand` (a value that is neither
--- an expression nor a boolean, a number or a string), `non_finite_number`, `null_operand` (`query.null` compared with an
--- operator: use `is_null`), `not_a_predicate`, `empty_list`, `invalid_count`, `invalid_direction`, `invalid_nulls_order`,
--- `placeholder_mismatch` or `invalid_text`. `context.operation` names the call.
---@class hecate.query.InvalidExpressionError : hecate.core.ArgumentError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.InvalidExpressionError
local InvalidExpressionError = core.error_class(
  "InvalidExpressionError", "hecate.query.InvalidExpressionError", core.ArgumentError)

--- A relation, attribute or alias name that is not a non-empty string without NUL, a duplicated attribute name, or an
--- attribute name that collides with a member of the relation. `context.reason` is `invalid_name`, `duplicate_name` or
--- `reserved_name`.
---@class hecate.query.InvalidNameError : hecate.core.ArgumentError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.InvalidNameError
local InvalidNameError = core.error_class("InvalidNameError", "hecate.query.InvalidNameError", core.ArgumentError)

--- A visitor that has no handler for the kind of a node it is given (`Node:accept`). `context.kind` is the kind.
---@class hecate.query.UnsupportedNodeError : hecate.core.ArgumentError
---@field context { kind: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.UnsupportedNodeError
local UnsupportedNodeError = core.error_class(
  "UnsupportedNodeError", "hecate.query.UnsupportedNodeError", core.ArgumentError)

return {
  InvalidExpressionError = InvalidExpressionError,
  InvalidNameError = InvalidNameError,
  UnsupportedNodeError = UnsupportedNodeError,
}
