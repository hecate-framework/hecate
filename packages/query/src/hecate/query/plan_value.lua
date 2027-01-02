-- The result of `Evaluator:compile` (ADR 0036): an immutable value that holds the bound parameters and the name of the
-- evaluator that made it. Public API: `hecate.query.Plan` is this class, which a translator subclasses.
global <const> require, type, pairs, error

local core = require("hecate.core")
local errors = require("hecate.query.errors")
local node = require("hecate.query.node")

--- What `Evaluator:compile` returns: an immutable value, compared by value. `parameters` holds the values bound by the
--- `parameter` nodes of the tree (one per node, none interpolated, none added or dropped), **in the order in which the
--- evaluator binds them**, which each evaluator documents (ADR 0036, amendment of 2026-12-21). A dialect with numbered
--- placeholders (`$1`) or an evaluator over lists may follow the depth-first, left-to-right walk of the tree; a dialect with
--- positional placeholders (`?`) follows the order of its text, which is not the order of the walk; `evaluator` is the `name()` of the evaluator that compiled it. An implementation subclasses `Plan` and adds
--- what it needs to run it (for SQL the text, for lists a closure pipeline) as further fields given to the constructor.
--- Compiling is separate from running so that a plan is reused.
---@class hecate.query.Plan
---@field parameters hecate.query.NodeList  the bound values, in the order in which the evaluator binds them (documented by it)
---@field evaluator string  the name of the evaluator that compiled the plan
---@overload fun(fields: { parameters: any[], evaluator: string, [string]: any }): hecate.query.Plan
local Plan = core.value_class("Plan")

--- Raises `InvalidExpressionError` `invalid_operand` with the message `message`.
local function invalid(message)
  error(errors.InvalidExpressionError("query.Plan: " .. message,
    { context = { reason = "invalid_operand", operation = "query.Plan" } }), 3)
end

--- Checks `fields` and stores them, `parameters` as an immutable list.
--- Complexity: time O(n + f), space O(n + f)
--- n number of parameters
--- f number of other fields
---@param fields { parameters: any[], evaluator: string, [string]: any }  `parameters` is copied into an immutable list;
--- the other fields (those that a subclass adds) are stored as given, not copied: the immutability of a plan is shallow, a
--- table or a closure given as a field stays the caller's to keep unchanged
function Plan:init(fields)
  if type(fields) ~= "table" then invalid("the fields must be a table") end
  if type(fields.evaluator) ~= "string" or fields.evaluator == "" then invalid("evaluator must be a non-empty string") end
  if type(fields.parameters) ~= "table" then invalid("parameters must be a list") end
  -- one value per `parameter` node of a tree: the bound is the size of a tree, not that of one list (a batch insert binds
  -- tuples times attributes)
  local length = node.sequence_length("query.Plan", fields.parameters, "parameters", node.MAX_WEIGHT)
  for key, value in pairs(fields) do
    if key ~= "parameters" then self[key] = value end
  end
  local copy = {}
  for index = 1, length do copy[index] = fields.parameters[index] end
  self.parameters = node.NodeList(copy, node.MAX_WEIGHT)
end
core.finalise(Plan)

return { Plan = Plan }
