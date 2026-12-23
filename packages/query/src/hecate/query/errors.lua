-- The error classes of the query builder (ADR 0018): building an expression with an invalid operand is a programmer error, so
-- three of them are `ArgumentError`s (`InvalidExpressionError`, `InvalidNameError`, `UnsupportedNodeError`); a builder called
-- on a statement in the wrong state raises `QueryStateError`, a `StateError` (the arguments are valid, the statement is not).
global <const> require

local core = require("hecate.core")

--- An operand or an argument that cannot take part in an expression, a tree that exceeds a limit, or a statement that is not
--- complete. `context.reason` is the stable identifier, `context.operation` names the call. The reasons are listed in the README
--- of the package ("Errors"): `missing_operand`, `invalid_operand`, `non_finite_number`, `null_operand`, `not_a_predicate`,
--- `constant_predicate`, `empty_list`, `invalid_count`, `invalid_text`, `invalid_nulls_order`, `placeholder_mismatch`,
--- `not_a_query`, `not_a_relation`, `aliased_target`, `unnamed_input`, `unknown_qualifier`, `arity_mismatch`,
--- `aggregate_misplaced`, `nested_aggregate`, `not_grouped`, `ordering_of_ordering`, `offset_of_limit`, `attribute_in_values`,
--- `incomplete_statement`, `unknown_option`, `conflicting_options`, `reserved_field`, `invalid_default`, `invalid_constant`,
--- `invalid_data_type`, `invalid_action`, `identity_misuse`, `placeholder_in_definition`, `subquery_in_definition`,
--- `multiple_primary_keys`, `missing_attribute_names`, `invalid_recursion`, and the limits `too_deep`, `too_many_items` and
--- `too_large`.
---@class hecate.query.InvalidExpressionError : hecate.core.ArgumentError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.InvalidExpressionError
local InvalidExpressionError = core.error_class(
  "InvalidExpressionError", "hecate.query.InvalidExpressionError", core.ArgumentError)

--- A relation, attribute or alias name that is not a valid name (a non-empty string of valid UTF-8, without control
--- character, of at most 128 bytes), a duplicated name, an attribute that is not declared (a closed namespace read, a statement
--- on a closed relation, a definition that names an attribute it does not define), or two inputs with the same qualifier.
--- `context.reason` is `invalid_name`, `duplicate_name`, `unknown_attribute`, `ambiguous_qualifier` or `same_name`.
---@class hecate.query.InvalidNameError : hecate.core.ArgumentError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.InvalidNameError
local InvalidNameError = core.error_class("InvalidNameError", "hecate.query.InvalidNameError", core.ArgumentError)

--- A builder called on a statement that is not in a state that allows it: a source, a `where` or a `returning` that is set
--- twice, `where` and `unrestricted()` together. It is a `hecate.core.StateError`, not an argument error: the arguments are valid,
--- the statement it is applied to is not in the right state. `context.reason` is `source_already_set`, `where_already_set`,
--- `returning_already_set` or `conflicting_scope`; `context.operation` names the call.
--- `incomplete_statement` is not one of them: `statement:check()`, which a translator calls on the statement it is handed, raises an
--- `InvalidExpressionError` (an argument error), because the problem is met when `compile` receives the statement.
---@class hecate.query.QueryStateError : hecate.core.StateError
---@field context { reason: string, operation: string, [string]: any }
---@overload fun(fields: hecate.core.ErrorFields|string, extra?: hecate.core.ErrorFields): hecate.query.QueryStateError
local QueryStateError = core.error_class("QueryStateError", "hecate.query.QueryStateError", core.StateError)

--- A visitor or an evaluator that has no handler for the kind of a node it is given (`Node:accept`, `Evaluator:compile`).
--- `context.kind` is the kind.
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
