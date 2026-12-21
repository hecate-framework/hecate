-- Type limits and transactional DDL of each dialect (OQ-176, OQ-177).
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local T = test.Case("SqlTypeLimitsTest")

local function create(type_node)
  return query.definition.create_relation("t", query.definition.attribute_definition("a", type_node))
end

local function translate(dialect, definition) return sql.dialect.translate({ dialect = dialect }, definition)[1].text end

local function refused(case, dialect, definition, limit)
  local err = case:assert_error(function() translate(dialect, definition) end)
  case:assert_true(core.is_instance_of(err, sql.TranslationError), tostring(err))
  case:assert_equal("type_limit", err.context.reason)
  case:assert_equal(limit, err.context.limit)
end

local TYPES = query.definition.types

local CASES = {
  { "postgresql", 1000, nil, 10485760 },
  { "mysql", 65, 30, 16383 },
  { "mariadb", 65, 38, 16383 },
  { "sqlserver", 38, nil, 4000 },
}

for _, row in ipairs(CASES) do
  local dialect, precision, scale, length = row[1], row[2], row[3], row[4]
  T["test_" .. dialect .. "_accepts_its_limits_and_refuses_beyond"] = function(self)
    translate(dialect, create(TYPES.decimal(precision, scale or 0)))
    refused(self, dialect, create(TYPES.decimal(precision + 1, 0)), "decimal_precision")
    translate(dialect, create(TYPES.varchar(length)))
    refused(self, dialect, create(TYPES.varchar(length + 1)), "varchar_length")
    if scale ~= nil then refused(self, dialect, create(TYPES.decimal(precision, scale + 1)), "decimal_scale") end
  end
end

function T:test_sqlite_enforces_no_limit()
  translate("sqlite", create(TYPES.decimal(500, 100)))
  translate("sqlite", create(TYPES.varchar(1000000)))
end

function T:test_an_alteration_checks_the_limits_too()
  local alter = query.definition.alter_relation("t", query.definition.alter_attribute("a", { type = TYPES.varchar(10485761) }))
  refused(self, "postgresql", alter, "varchar_length")
end

function T:test_the_descriptor_reports_the_limits_and_transactional_ddl()
  local expected = { postgresql = true, sqlite = true, sqlserver = true, mysql = false, mariadb = false }
  for dialect, transactional in pairs(expected) do
    local descriptor = sql.dialect.describe(dialect, "1.0", { returning = true })
    self:assert_equal(dialect, descriptor.dialect)
    self:assert_equal(transactional, descriptor.capabilities.transactional_ddl)
    self:assert_equal(true, descriptor.capabilities.returning)
    self:assert_equal("table", type(descriptor.capabilities.type_limits))
  end
  self:assert_equal(65, sql.dialect.describe("mysql", "8").capabilities.type_limits.decimal_precision)
  self:assert_equal(nil, sql.dialect.describe("sqlite", "3").capabilities.type_limits.varchar_length)
end

function T:test_the_fake_driver_reports_the_capabilities_of_its_dialect()
  local descriptor = sql.FakeDriver({ dialect = "postgresql" }):descriptor()
  self:assert_equal(true, descriptor.capabilities.transactional_ddl)
  self:assert_equal(false, descriptor.capabilities.returning)
end

return T
