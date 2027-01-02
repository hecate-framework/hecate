---@diagnostic disable: need-check-nil, param-type-mismatch, undefined-field, inject-field, assign-type-mismatch
-- Attributes of a declared data type: read as the value classes of `hecate.sql`, written and queried as parameters
-- (OQ-183 (4) and (5), OQ-204).
local test = require("hecate.test")
local core = require("hecate.core")
local schema = require("hecate.schema")
local query = require("hecate.query")
local sql = require("hecate.sql")
local orm = require("hecate.orm")
local T = test.Case("OrmTypedTest")

local types = query.definition.types
local ID = "12345678-1234-5678-1234-567812345678"

local Invoice = core.class("Invoice", nil, { implements = { orm.Entity } })
function Invoice.entity()
  return orm.entity({ relation = "invoices", key = { "id" },
    attributes = { id = schema.string(), due = schema.any(), total = schema.any(), at = schema.any(), tags = schema.any() },
    types = { id = types.uuid, due = types.date, total = types.decimal(10, 2), at = types.timestamp,
      tags = types.array(types.text) } })
end
core.finalise(Invoice)

local function setup(dialect, tuple)
  local driver = sql.FakeDriver({ dialect = dialect })
  if tuple then driver:respond("^SELECT", function() return sql.ResultSet({ columns = {}, tuples = { tuple } }) end) end
  return driver, sql.Pool({ driver = driver, url = "fake://", max_size = 2 })
end

local function statements(driver)
  local list = {}
  for _, connection in ipairs(driver.connections) do
    for _, record in ipairs(connection.statements) do list[#list + 1] = record end
  end
  return list
end

-- What SQLite gives: text, and a float for a `NUMERIC` column.
local function stored()
  return { id = ID, due = "2027-01-02", total = 12.5, at = "2027-01-02 03:04:05", tags = sql.NULL }
end

function T:test_a_tuple_is_read_as_the_declared_types()
  local _, pool = setup("sqlite", stored())
  local uow <close> = orm.UnitOfWork(pool)
  local invoice = uow:repository(Invoice):find(sql.Uuid(ID))
  self:assert_true(invoice.id == sql.Uuid(ID))
  self:assert_true(invoice.due == sql.Date(2027, 1, 2))
  self:assert_true(invoice.total == sql.Decimal("12.50"))
  self:assert_true(invoice.at == sql.Timestamp(sql.Date(2027, 1, 2), 3, 4, 5))
  self:assert_equal(nil, invoice.tags)
  self:assert_true(uow:get(Invoice, sql.Uuid(ID)) == invoice)
  self:assert_equal(0, #uow:changes().updates)
end

function T:test_a_number_is_a_decimal_only_when_it_is_exact()
  local meta = orm.of(Invoice)
  self:assert_equal("12.00", tostring(meta:decode("total", 12)))
  self:assert_equal("-0.10", tostring(meta:decode("total", -0.1)))
  for _, inexact in ipairs({ 12.567, 1234567890123456.7, 1 / 0, 0 / 0 }) do
    self:assert_false(pcall(meta.decode, meta, "total", inexact))
  end
end

function T:test_a_value_that_cannot_be_read_as_its_type_is_refused_without_being_shown()
  for name, value in pairs({ due = "infinity", total = 12.567, tags = "{secret}", id = 7 }) do
    local tuple = stored()
    tuple[name] = value
    local _, pool = setup("sqlite", tuple)
    local uow <close> = orm.UnitOfWork(pool)
    local ok, failure = pcall(function() return uow:repository(Invoice):all() end)
    self:assert_false(ok)
    self:assert_equal(name, failure.context.attribute)
    self:assert_true(tostring(failure):find(tostring(value), 1, true) == nil or name == "id", tostring(failure))
  end
end

function T:test_an_insert_and_an_update_bind_the_typed_values()
  local driver, pool = setup("postgresql")
  local uow <close> = orm.UnitOfWork(pool)
  local invoice = uow:add(core.allocate(Invoice))
  invoice.id, invoice.due, invoice.total = sql.Uuid(ID), sql.Date(2027, 1, 2), sql.Decimal("12.50")
  invoice.at, invoice.tags = sql.Timestamp(sql.Date(2027, 1, 2), 3, 4, 5), { "a", "b" }
  uow:commit()
  local insert = statements(driver)[2]
  -- by attribute name: at, due, id, tags, total
  self:assert_true(insert.parameters[1] == invoice.at)
  self:assert_true(insert.parameters[4] == sql.Array({ "a", "b" }))
  invoice.tags[2] = "c"
  uow:commit()
  local update = statements(driver)[5]
  self:assert_match("^UPDATE", update.text)
  self:assert_true(update.parameters[1] == sql.Array({ "a", "c" }))
  self:assert_true(update.parameters[2] == invoice.id)
end

function T:test_a_value_of_another_type_is_refused_on_write()
  local driver, pool = setup("postgresql")
  local uow <close> = orm.UnitOfWork(pool)
  local invoice = uow:add(core.allocate(Invoice))
  invoice.id, invoice.due = sql.Uuid(ID), "2027-01-02"
  local ok, failure = pcall(uow.commit, uow)
  self:assert_false(ok)
  self:assert_equal("due", failure.context.attribute)
  self:assert_equal("ROLLBACK", statements(driver)[2].text)
end

function T:test_arrays_are_refused_outside_postgresql()
  local _, pool = setup("sqlite")
  local uow <close> = orm.UnitOfWork(pool)
  local invoice = uow:add(core.allocate(Invoice))
  invoice.id, invoice.tags = sql.Uuid(ID), { "a" }
  local ok, failure = pcall(uow.commit, uow)
  self:assert_false(ok)
  self:assert_match("PostgreSQL", tostring(failure))
end

function T:test_predicates_and_finders_are_typed()
  local driver, pool = setup("postgresql")
  local uow <close> = orm.UnitOfWork(pool)
  local invoices = uow:repository(Invoice)
  local relation = orm.relation(Invoice)
  invoices:where(relation.due:less_than(sql.Date(2027, 1, 2)))
  invoices:find_by({ tags = { "a" }, total = sql.Decimal("1.00") })
  local sent = statements(driver)
  self:assert_true(sent[1].parameters[1] == sql.Date(2027, 1, 2))
  self:assert_true(sent[2].parameters[1] == sql.Array({ "a" }))
  local ok, failure = pcall(function() return relation.due:equals("2027-01-02") end)
  self:assert_false(ok)
  self:assert_equal("type_mismatch", failure.context.reason)
end

function T:test_the_declaration_of_types_is_validated()
  local base = { relation = "r", key = { "id" }, attributes = { id = schema.integer() } }
  for _, bad in ipairs({ { other = types.date }, { id = types.integer }, { id = "date" } }) do
    base.types = bad
    local ok, failure = pcall(orm.entity, base)
    self:assert_false(ok)
    self:assert_true(core.is_instance_of(failure, core.ArgumentError))
  end
end

-- A foreign key holds the values of the key it refers to; the link relation of a many_to_many is typed by the keys.
local Line = core.class("Line", nil, { implements = { orm.Entity } })
local Tag = core.class("Tag", nil, { implements = { orm.Entity } })
local Note = core.class("Note", nil, { implements = { orm.Entity } })
function Line.entity()
  return orm.entity({ relation = "lines", key = { "id" },
    attributes = { id = schema.integer(), invoice_id = schema.string() },
    associations = { invoice = { kind = "belongs_to", target = Invoice, foreign_key = { "invoice_id" } } } })
end
function Tag.entity() return orm.entity({ relation = "tags", key = { "id" }, attributes = { id = schema.integer() } }) end
function Note.entity()
  return orm.entity({ relation = "notes", key = { "id" }, attributes = { id = schema.string() },
    types = { id = types.uuid },
    associations = { tags = { kind = "many_to_many", target = Tag,
      through = { relation = "note_tags", source_key = { "note_id" }, target_key = { "tag_id" } } } } })
end
core.finalise(Line)
core.finalise(Tag)
core.finalise(Note)

function T:test_a_foreign_key_declares_the_type_of_the_key()
  local ok, failure = pcall(function() return orm.of(Line):association("invoice") end)
  self:assert_false(ok)
  self:assert_match("same type", tostring(failure))
end

function T:test_a_link_relation_is_read_with_the_types_of_the_keys()
  local driver, pool = setup("sqlite")
  driver:respond("note_tags", sql.ResultSet({ columns = {}, tuples = { { note_id = ID, tag_id = 1 } } }))
  driver:respond('FROM "tags"', sql.ResultSet({ columns = {}, tuples = { { id = 1 } } }))
  local uow <close> = orm.UnitOfWork(pool)
  local note = uow:attach(Note, { id = ID })
  uow:load(note, "tags")
  self:assert_equal(1, #note.tags)
end

local Price = core.class("Price", nil, { implements = { orm.Entity } })
function Price.entity()
  return orm.entity({ relation = "prices", key = { "amount" }, attributes = { amount = schema.any() },
    types = { amount = types.decimal(10, 2) } })
end
core.finalise(Price)

local Switch = core.class("Switch", nil, { implements = { orm.Entity } })
function Switch.entity()
  return orm.entity({ relation = "switches", key = { "id" },
    attributes = { id = schema.integer(), active = schema.optional(schema.boolean()) },
    types = { active = types.boolean } })
end
core.finalise(Switch)

-- SQLite, MySQL and MariaDB give a boolean back as 0 or 1.
function T:test_a_boolean_is_read_from_0_1_or_a_boolean()
  local meta = orm.of(Switch)
  for stored_value, expected in pairs({ [0] = false, [1] = true, [false] = false, [true] = true }) do
    self:assert_equal(expected, meta:decode("active", stored_value))
  end
  self:assert_equal(nil, meta:decode("active", sql.NULL))
  for _, other in ipairs({ 2, -1, 0.0, 1.0, "0", "1", "true", "t", "" }) do
    local ok, failure = pcall(meta.decode, meta, "active", other)
    self:assert_false(ok, tostring(other))
    self:assert_equal("active", failure.context.attribute)
  end
end

function T:test_only_a_boolean_is_written_or_compared_to_a_boolean()
  local driver, pool = setup("sqlite", { id = 1, active = 0 })
  local uow <close> = orm.UnitOfWork(pool)
  local switches = uow:repository(Switch)
  local found = switches:find(1)
  self:assert_equal(false, found.active)
  self:assert_equal(0, #uow:changes().updates)
  found.active = true
  uow:commit()
  self:assert_equal(true, statements(driver)[3].parameters[1])
  found.active = 1
  local ok, failure = pcall(uow.commit, uow)
  self:assert_false(ok)
  self:assert_equal("active", failure.context.attribute)
  local active = orm.relation(Switch).active
  for _, bad in ipairs({ 1, 0, "true" }) do
    local refused, why = pcall(active.equals, active, bad)
    self:assert_false(refused)
    self:assert_equal("type_mismatch", why.context.reason)
    self:assert_false(pcall(switches.find_by, switches, { active = bad }))
  end
  switches:find_by({ active = false })
  local sent = statements(driver)
  self:assert_equal(false, sent[#sent].parameters[1])
end

-- The database gives a decimal at the scale of its attribute: `1.5` added here is `1.50` when read.
function T:test_decimals_of_one_value_are_one_identity()
  local _, pool = setup("postgresql", { amount = sql.Decimal("1.50") })
  local uow <close> = orm.UnitOfWork(pool)
  local added = uow:add(core.allocate(Price))
  added.amount = sql.Decimal("1.5")
  uow:commit()
  self:assert_true(uow:repository(Price):all()[1] == added)
  for _, text in ipairs({ "1.50", "01.500" }) do
    self:assert_true(uow:get(Price, sql.Decimal(text)) == added, text)
  end
  self:assert_equal(nil, uow:get(Price, sql.Decimal("15")))
  local zero = uow:add(core.allocate(Price))
  zero.amount = sql.Decimal("-0.0")
  uow:commit()
  self:assert_true(uow:get(Price, sql.Decimal(0)) == zero)
end

function T:test_the_same_decimal_at_another_scale_is_not_a_change()
  local driver, pool = setup("sqlite", stored())
  local uow <close> = orm.UnitOfWork(pool)
  local invoice = uow:repository(Invoice):find(sql.Uuid(ID))
  invoice.total = sql.Decimal("12.5000")
  self:assert_equal(0, #uow:changes().updates)
  local before = #statements(driver)
  uow:commit()
  self:assert_equal(before, #statements(driver))
end

return T
