-- The attributes that are not a number or a string declare their type; the
-- fake driver stands in for a real one.
local core = require("hecate.core")
local query = require("hecate.query")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local orm = require("hecate.orm")

local types = query.definition.types
local Invoice = core.class("Invoice", nil, { implements = { orm.Entity } })
function Invoice.entity()
  return orm.entity({
    relation = "invoices",
    key = { "id" },
    attributes = {
      id = schema.integer(), paid = schema.boolean(),
      due = schema.any(), total = schema.any(),
    },
    types = {
      paid = types.boolean, due = types.date, total = types.decimal(12, 2),
    },
  })
end
core.finalise(Invoice)

reactor.run(function()
  local driver = sql.FakeDriver({ dialect = "sqlite" })
  -- SQLite gives a boolean as 0 or 1, a date as text, a `NUMERIC` as a number.
  driver:respond("^SELECT", sql.ResultSet({
    columns = {
      { name = "id" }, { name = "paid" }, { name = "due" }, { name = "total" },
    },
    rows = { { 1, 0, "2027-01-31", 12.5 } },
  }))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local uow <close> = orm.UnitOfWork(pool)

  local due = orm.relation(Invoice).due
  local invoice = uow:repository(Invoice):where(due:less_than(sql.Date(2027, 2, 1)))[1]
  print(invoice.paid, invoice.due, invoice.total)
  -- Prints: false	2027-01-31	12.50
  local _, refused = pcall(due.equals, due, "2027-01-31")
  print((refused --[[@as hecate.core.Error]]).context.reason)
  -- Prints: type_mismatch
end)
