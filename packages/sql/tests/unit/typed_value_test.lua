---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field
-- The value classes of `hecate.sql` in an expression tree, per dialect (OQ-204).
local test = require("hecate.test")
local query = require("hecate.query")
local sql = require("hecate.sql")
local T = test.Case("SqlTypedValueTest")

local DIALECTS = { "postgresql", "mysql", "mariadb", "sqlite", "sqlserver" }
local events = query.relation("events")

local function translate(dialect, expression)
  return sql.dialect.translate({ dialect = dialect, version = "99" }, expression)[1]
end

function T:test_every_dialect_binds_the_typed_values()
  local values = { sql.Date(2027, 1, 2), sql.Timestamp(sql.Date(2027, 1, 2), 3, 4, 5), sql.Decimal("1.50"),
    sql.Uuid("12345678-1234-5678-1234-567812345678") }
  for _, dialect in ipairs(DIALECTS) do
    local statement = translate(dialect, query.insert(events, { "a", "b", "c", "d" }):values(values))
    for index, value in ipairs(values) do self:assert_true(statement.parameters[index] == value, dialect) end
    self:assert_true(statement.text:find("2027", 1, true) == nil, statement.text)
  end
end

function T:test_arrays_exist_only_in_postgresql()
  local insert = query.insert(events, { "tags" }):values({ sql.Array({ 1, sql.NULL }) })
  self:assert_equal(2, #translate("postgresql", insert).parameters[1])
  local create = query.definition.create_relation("events",
    query.definition.attribute_definition("tags", query.definition.types.array(query.definition.types.integer)))
  self:assert_match("INTEGER%[%]", translate("postgresql", create).text)
  for _, dialect in ipairs({ "mysql", "mariadb", "sqlite", "sqlserver" }) do
    for _, expression in ipairs({ insert, create }) do
      local ok, failure = pcall(translate, dialect, expression)
      self:assert_false(ok)
      self:assert_equal("unsupported_feature", failure.context.reason)
      self:assert_match("PostgreSQL", tostring(failure))
    end
  end
end

function T:test_a_timestamp_of_a_tree_is_in_utc()
  local offset = sql.Timestamp(sql.Date(2027, 1, 2), 3, 4, 5, 60)
  for _, dialect in ipairs(DIALECTS) do
    local ok, failure = pcall(translate, dialect, events.at and query.from(events):selection(events.at:equals(offset)))
    self:assert_false(ok)
    self:assert_equal("unsupported_value", failure.context.reason)
  end
end

function T:test_an_array_is_an_immutable_sequence()
  local items = { 1, { 2, 3 } }
  local array = sql.Array(items)
  items[1] = 9
  self:assert_equal(1, array[1])
  self:assert_equal(2, #array[2])
  self:assert_equal("array_type", array:data_type_kind())
  self:assert_equal("Array(2 elements)", tostring(array))
  self:assert_true(array == sql.Array({ 1, { 2, 3 } }))
  self:assert_false(pcall(function() array[1] = 2 end))
  for _, bad in ipairs({ { 1, nil, 3 }, { print }, { a = 1 }, { { { { { { { 1 } } } } } } } }) do
    self:assert_false(pcall(sql.Array, bad))
  end
end

return T
