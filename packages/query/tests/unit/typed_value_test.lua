---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, missing-fields
-- Typed values as literals and the declared data types of a namespace (OQ-183 (4) and (5), OQ-204).
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local T = test.Case("QueryTypedValueTest")

local types = query.definition.types

local Day = core.value_class("Day", nil, { implements = { query.TypedValue } })
function Day:init(text) self.text = text end
function Day:data_type_kind() return "date_type" end
function Day:__tostring() return self.text end
core.finalise(Day)

local function reason(self, fn)
  local ok, failure = pcall(fn)
  self:assert_false(ok)
  return failure.context.reason
end

function T:test_a_typed_value_is_bound_as_a_parameter_wherever_a_literal_is()
  local events = query.relation("events")
  local day = Day("2027-01-01")
  local predicate = events.day:equals(day):conjunction(events.day:between(day, day), events.day:in_list({ day }),
    query.raw("day = ?", { day }))
  self:assert_match("parameter%(<table>%)", tostring(predicate))
  self:assert_match("2027%-01%-01", predicate:describe({ values = true }))
  query.insert(events, { "day" }):values({ day }):check()
  query.update(events, { day = day }):where(events.id:equals(1)):check()
end

function T:test_a_table_that_is_not_a_typed_value_is_still_refused()
  local events = query.relation("events")
  self:assert_equal("invalid_operand", reason(self, function() return events.day:equals({ "2027-01-01" }) end))
end

function T:test_a_definition_writes_no_typed_value_inline()
  self:assert_equal("invalid_default", reason(self, function()
    return query.definition.attribute_definition("day", types.date, { default = Day("2027-01-01") })
  end))
end

function T:test_a_typed_namespace_refuses_an_operand_of_another_type()
  local events = query.relation("events", { attribute_names = { "id", "day", "price" },
    attribute_types = { day = types.date, price = types.decimal(10, 2) } })
  local day = Day("2027-01-01")
  events.day:equals(day)
  events.day:in_list({ day, day })
  events.day:is_null()
  events.price:greater_than(10)
  events.id:equals("anything")
  for _, build in ipairs({
    function() return events.day:equals("2027-01-01") end,
    function() return query.parameter("x"):equals(events.day) end,
    function() return events.day:between(day, 3) end,
    function() return events.day:in_list({ day, "2027-01-01" }) end,
    function() return events.price:less_than(1.5) end,
    function() return events.price:equals(day) end,
  }) do
    self:assert_equal("type_mismatch", reason(self, build))
  end
end

function T:test_a_boolean_attribute_takes_only_a_boolean()
  local events = query.relation("events", { attribute_types = { done = types.boolean } })
  events.done:equals(true)
  events.done:in_list({ false, true })
  query.parameter(false):equals(events.done)
  events.done:equals(events.other)
  events.done:is_null()
  for _, build in ipairs({
    function() return events.done:equals(1) end,
    function() return events.done:not_equals("true") end,
    function() return query.parameter(0):equals(events.done) end,
    function() return events.done:in_list({ true, 0 }) end,
    function() return events.done:equals(Day("2027-01-01")) end,
  }) do
    self:assert_equal("type_mismatch", reason(self, build))
  end
end

function T:test_attribute_types_are_checked()
  self:assert_equal("unknown_attribute", reason(self, function()
    return query.relation("events", { attribute_names = { "id" }, attribute_types = { day = types.date } })
  end))
  self:assert_equal("invalid_operand", reason(self, function()
    return query.relation("events", { attribute_types = { day = "date" } })
  end))
end

function T:test_an_array_type_holds_a_data_type()
  self:assert_equal("array_type", types.array(types.integer).kind)
  self:assert_equal("invalid_data_type", reason(self, function() return types.array("integer") end))
end

return T
