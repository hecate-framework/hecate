-- A repository reads entities through a unit of work; `with` loads an
-- association for the whole list in one query, not one per entity.
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local orm = require("hecate.orm")

local Book
local Author = core.class("Author", nil, { implements = { orm.Entity } })
function Author.entity()
  return orm.entity({
    relation = "authors",
    key = { "id" },
    attributes = { id = schema.integer(), name = schema.string() },
    associations = {
      books = {
        kind = "has_many",
        target = function() return Book end,
        foreign_key = { "author_id" },
      },
    },
  })
end
core.finalise(Author)

Book = core.class("Book", nil, { implements = { orm.Entity } })
function Book.entity()
  return orm.entity({
    relation = "books",
    key = { "id" },
    attributes = { id = schema.integer(), author_id = schema.integer() },
    associations = {
      author = {
        kind = "belongs_to",
        target = Author,
        foreign_key = { "author_id" },
      },
    },
  })
end
core.finalise(Book)

reactor.run(function()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond('FROM "authors"', sql.ResultSet({
    columns = { { name = "id" }, { name = "name" } },
    rows = { { 1, "Herbert" }, { 2, "Le Guin" } },
  }))
  driver:respond('FROM "books"', sql.ResultSet({
    columns = { { name = "id" }, { name = "author_id" } },
    rows = { { 10, 1 }, { 11, 1 }, { 12, 2 } },
  }))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local uow <close> = orm.UnitOfWork(pool)

  local authors = uow:repository(Author):all({ with = { "books" } })
  print(#authors[1].books, #authors[2].books)
  -- Prints: 2	1
  print(#driver.connections[1].statements)
  -- Prints: 2
  print(uow:is_loaded(authors[1], "books"))
  -- Prints: true

  -- The identity map gives one instance per row.
  print(authors[1].books[1].id)
  -- Prints: 10

  -- A predicate is built over the attribute references of a class.
  local name = orm.relation(Author).name
  uow:repository(Author):where(name:equals("Herbert"))
  print(driver.connections[1].statements[3].parameters[1])
  -- Prints: Herbert
end)
