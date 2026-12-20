-- The error classes of the query builder (ADR 0018): every one is an `ArgumentError`, because building an expression
-- with an invalid operand is a programmer error.
global <const> require

local core = require("hecate.core")

--- An operand or an argument that cannot take part in an expression, or a tree that exceeds a limit. `context.reason` is
--- the stable identifier, `context.operation` names the call. The reasons are listed in the README of the package
--- ("Errors"): among them `missing_operand`, `invalid_operand`, `non_finite_number`, `null_operand`, `not_a_predicate`,
--- `empty_list`, `invalid_count`, `invalid_text`, `placeholder_mismatch`, `not_a_query`, `arity_mismatch`, `unknown_option`,
--- `reserved_field`, and the limits `too_deep` and `too_many_items`.
---@class hecate.query.InvalidExpressionError : hecate.core.ArgumentError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.InvalidExpressionError
local InvalidExpressionError = core.error_class(
  "InvalidExpressionError", "hecate.query.InvalidExpressionError", core.ArgumentError)

--- A relation, attribute or alias name that is not a valid name (a non-empty string of valid UTF-8, without control
--- character, of at most 128 bytes), a duplicated name, an attribute that a closed namespace does not declare, or two inputs
--- with the same qualifier. `context.reason` is `invalid_name`, `duplicate_name`, `unknown_attribute`, `ambiguous_qualifier`
--- or `same_name`.
---@class hecate.query.InvalidNameError : hecate.core.ArgumentError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.InvalidNameError
local InvalidNameError = core.error_class("InvalidNameError", "hecate.query.InvalidNameError", core.ArgumentError)

--- A builder called on a statement that is not in a state that allows it: a source, a `where` or a `returning` that is set
--- twice, `where` and `all_rows()` together. It is a `hecate.core.StateError`, not an argument error: the arguments are valid,
--- the statement it is applied to is not in the right state. `context.reason` is `source_already_set`, `where_already_set`,
--- `returning_already_set` or `conflicting_scope`; `context.operation` names the call.
---@class hecate.query.QueryStateError : hecate.core.StateError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.QueryStateError
local QueryStateError = core.error_class("QueryStateError", "hecate.query.QueryStateError", core.StateError)

--- A visitor that has no handler for the kind of a node it is given (`Node:accept`). `context.kind` is the kind.
---@class hecate.query.UnsupportedNodeError : hecate.core.ArgumentError
---@field context { kind: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.UnsupportedNodeError
local UnsupportedNodeError = core.error_class(
  "UnsupportedNodeError", "hecate.query.UnsupportedNodeError", core.ArgumentError)

return {
  InvalidExpressionError = InvalidExpressionError,
  InvalidNameError = InvalidNameError,
  QueryStateError = QueryStateError,
  UnsupportedNodeError = UnsupportedNodeError,
}
