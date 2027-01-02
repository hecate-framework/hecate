-- The attributes of a declared type, through the ORM and the real database that
-- HECATE_TEST_DATABASE_URL names: written, read back by a new unit of work,
-- queried and loaded through associations (OQ-204). Without a database the test
-- is skipped, and it fails when HECATE_REQUIRE_DATABASE=1.
---@diagnostic disable: need-check-nil, undefined-field, param-type-mismatch
local test = require("hecate.test")
local core = require("hecate.core")
local schema = require("hecate.schema")
local query = require("hecate.query")
local sql = require("hecate.sql")
local orm = require("hecate.orm")
local database = require("crud.database")

local T = test.Case("CrudTypedValuesTest")

local URL = os.getenv("HECATE_TEST_DATABASE_URL")
local types = query.definition.types
local column = query.definition.attribute_definition
local POSTGRESQL = URL ~= nil and URL:match("^postgres") ~= nil

local Label = core.class("Label", nil, { implements = { orm.Entity } })
local Entry = core.class("Entry", nil, { implements = { orm.Entity } })
local Invoice = core.class("Invoice", nil, { implements = { orm.Entity } })

function Label.entity()
  return orm.entity({ relation = "typed_labels", key = { "id" },
    attributes = { id = schema.any() }, types = { id = types.uuid } })
end

function Entry.entity()
  return orm.entity({ relation = "typed_entries", key = { "id" },
    attributes = { id = schema.integer(), invoice_id = schema.any(), paid = schema.boolean() },
    types = { invoice_id = types.uuid, paid = types.boolean } })
end

function Invoice.entity()
  local declared = { id = types.uuid, due = types.date, total = types.decimal(12, 2), issued = types.timestamp }
  local attributes = { id = schema.any(), due = schema.any(), total = schema.any(), issued = schema.any(),
    scan = schema.optional(schema.string()) }
  if POSTGRESQL then
    declared.tags, attributes.tags = types.array(types.text), schema.any()
  end
  return orm.entity({ relation = "typed_invoices", key = { "id" }, attributes = attributes, types = declared,
    associations = {
      entries = { kind = "has_many", target = Entry, foreign_key = { "invoice_id" } },
      labels = { kind = "many_to_many", target = Label,
        through = { relation = "typed_invoice_labels", source_key = { "invoice_id" }, target_key = { "label_id" } } },
    } })
end
core.finalise(Label)
core.finalise(Entry)
core.finalise(Invoice)

local RELATIONS = { "typed_invoice_labels", "typed_entries", "typed_invoices", "typed_labels" }

local function create(connection)
  for _, name in ipairs(RELATIONS) do
    connection:execute(query.definition.drop_relation(name, { if_exists = true }))
  end
  local invoice = { column("id", types.uuid, { not_null = true }), column("due", types.date),
    column("total", types.decimal(12, 2)), column("issued", types.timestamp), column("scan", types.binary),
    query.definition.primary_key({ "id" }) }
  if POSTGRESQL then table.insert(invoice, 2, column("tags", types.array(types.text))) end
  connection:execute(query.definition.create_relation("typed_invoices", table.unpack(invoice)))
  connection:execute(query.definition.create_relation("typed_labels", column("id", types.uuid, { not_null = true }),
    query.definition.primary_key({ "id" })))
  connection:execute(query.definition.create_relation("typed_entries", column("id", types.integer, { not_null = true }),
    column("invoice_id", types.uuid), column("paid", types.boolean), query.definition.primary_key({ "id" })))
  connection:execute(query.definition.create_relation("typed_invoice_labels",
    column("invoice_id", types.uuid, { not_null = true }), column("label_id", types.uuid, { not_null = true })))
end

function T:test_typed_attributes_are_written_and_read_back()
  if not URL then
    if os.getenv("HECATE_REQUIRE_DATABASE") == "1" then self:fail("no database: set HECATE_TEST_DATABASE_URL") end
    print("SKIP: no database (HECATE_TEST_DATABASE_URL)")
    return
  end
  local pool = database.pool(URL, 2)
  pool:with(create)
  local id = sql.Uuid("12345678-1234-5678-1234-567812345678")
  local label = sql.Uuid("87654321-4321-8765-4321-876543218765")
  local due, issued = sql.Date(2024, 2, 29), sql.Timestamp(sql.Date(2024, 2, 29), 13, 14, 15.5)

  do
    local uow <close> = orm.UnitOfWork(pool)
    local invoice = uow:add(core.allocate(Invoice))
    invoice.id, invoice.due, invoice.total, invoice.issued = id, due, sql.Decimal("1234567.50"), issued
    invoice.scan = "\0\1\255"
    if POSTGRESQL then invoice.tags = { "a,b", sql.NULL } end
    local entry = uow:add(core.allocate(Entry))
    entry.id, entry.invoice_id, entry.paid = 1, id, false
    uow:add(core.allocate(Label)).id = label
    uow:commit()
    pool:with(function(connection)
      local links = query.relation("typed_invoice_labels")
      connection:execute(query.insert(links, { "invoice_id", "label_id" }):values({ id, label }))
    end)
  end

  do
    local uow <close> = orm.UnitOfWork(pool)
    local invoices = uow:repository(Invoice)
    local relation = orm.relation(Invoice)
    local found = invoices:where(query.conjunction(relation.due:equals(due), relation.total:greater_than(1234567),
      relation.issued:between(issued, issued), relation.id:in_list({ id })), { with = { "entries", "labels" } })
    self:assert_equal(1, #found)
    local invoice = found[1]
    self:assert_true(invoice.id == id)
    self:assert_true(invoice.due == due)
    self:assert_true(invoice.total == sql.Decimal("1234567.50"), tostring(invoice.total))
    self:assert_equal(tostring(issued), tostring(invoice.issued))
    self:assert_equal("\0\1\255", invoice.scan)
    self:assert_equal(1, #invoice.entries)
    self:assert_equal(false, invoice.entries[1].paid)
    self:assert_equal(1, #uow:repository(Entry):where(orm.relation(Entry).paid:equals(false)))
    self:assert_true(invoice.labels[1].id == label)
    self:assert_true(invoices:find(id) == invoice)
    self:assert_equal(0, #uow:changes().updates)
    if POSTGRESQL then
      self:assert_equal("a,b", invoice.tags[1])
      self:assert_true(invoice.tags[2] == sql.NULL)
      self:assert_true(invoices:find_one_by({ tags = { "a,b", sql.NULL } }) == invoice)
      invoice.tags[2] = "c"
    end
    invoice.due, invoice.total = sql.Date(2025, 1, 1), sql.Decimal("0.01")
    invoice.entries[1].paid = true
    uow:commit()
  end

  do
    local uow <close> = orm.UnitOfWork(pool)
    local invoice = uow:repository(Invoice):find(id)
    self:assert_true(invoice.due == sql.Date(2025, 1, 1))
    self:assert_true(invoice.total == sql.Decimal("0.01"), tostring(invoice.total))
    if POSTGRESQL then self:assert_equal("c", invoice.tags[2]) end
    self:assert_equal(true, uow:repository(Entry):find(1).paid)
    uow:remove(invoice)
    uow:commit()
    self:assert_equal(nil, uow:repository(Invoice):find(id))
  end

  pool:with(function(connection)
    for _, name in ipairs(RELATIONS) do connection:execute(query.definition.drop_relation(name)) end
  end)
  pool:close()
end

return T
