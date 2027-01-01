-- The entities and their mapping. An entity holds data; it knows no
-- connection and no statement.
local core = require("hecate.core")
local schema = require("hecate.schema")
local orm = require("hecate.orm")

local Book

local Author = core.class("Author", nil, { implements = { orm.Entity } })

function Author.entity()
  return orm.entity({
    relation = "authors",
    key = { "id" },
    generated = { "id" },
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
    generated = { "id" },
    attributes = {
      id = schema.integer(),
      title = schema.string(),
      isbn = schema.string(),
      published = schema.integer(),
      author_id = schema.integer(),
    },
  })
end

core.finalise(Book)

return { Author = Author, Book = Book }
