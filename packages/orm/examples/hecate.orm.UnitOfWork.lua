-- A unit of work tracks entities and writes the change set in one
-- transaction. The fake driver stands in for a real one.
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local orm = require("hecate.orm")

-- The mapping sits next to the class; the entity knows no database.
local Book = core.class("Book", nil, { implements = { orm.Entity } })
function Book.entity()
  return orm.entity({
    relation = "books",
    key = { "id" },
    generated = { "id" },
    attributes = { id = schema.integer(), title = schema.string() },
  })
end
core.finalise(Book)

reactor.run(function()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond("^INSERT", sql.ResultSet({
    columns = {}, rows = {}, last_insert_id = 7,
  }))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local uow <close> = orm.UnitOfWork(pool)

  local book = uow:add(core.allocate(Book))
  book.title = "Dune"
  print(uow:state(book))
  -- Prints: new

  uow:commit()
  print(book.id, uow:state(book))
  -- Prints: 7	managed
  print(uow:get(Book, 7) == book)
  -- Prints: true

  -- A changed attribute is found by comparing with the snapshot.
  book.title = "Dune Messiah"
  print(#uow:changes().updates)
  -- Prints: 1
  uow:commit()

  local sent = {}
  for _, statement in ipairs(driver.connections[1].statements) do
    sent[#sent + 1] = statement.text
  end
  print(table.concat(sent, "\n"))
  -- Prints: BEGIN
  -- INSERT INTO "books" ("title") VALUES ($1)
  -- COMMIT
  -- BEGIN
  -- UPDATE "books" SET "title" = $1 WHERE "books"."id" = $2
  -- COMMIT
end)
