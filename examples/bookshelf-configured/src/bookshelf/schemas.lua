-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

-- An ISBN-13 written without hyphens: 13 digits that start with 978 or 979.
schemas.Isbn = schema.string({ pattern = "^97[89]%d+$", min_length = 13, max_length = 13 })

-- The first printed book is older than 1450; the upper bound leaves room for
-- announcements.
schemas.Year = schema.integer({ minimum = 1450, maximum = 2100 })

schemas.AuthorId = schema.integer({ minimum = 1 })
schemas.BookId = schema.integer({ minimum = 1 })

schemas.NewAuthor = schema.object({
  name = schema.string({ min_length = 1, max_length = 80 }),
})

schemas.Author = schema.object({
  id = schemas.AuthorId,
  name = schema.string(),
})

schemas.Authors = schema.array(schemas.Author)

schemas.NewBook = schema.object({
  title = schema.string({ min_length = 1, max_length = 120 }),
  isbn = schemas.Isbn,
  author_id = schemas.AuthorId,
  year = schema.optional(schemas.Year),
})

schemas.Book = schema.object({
  id = schemas.BookId,
  title = schema.string(),
  isbn = schema.string(),
  author_id = schemas.AuthorId,
  year = schema.optional(schema.integer()),
})

schemas.Books = schema.array(schemas.Book)

--- The filter of `GET /books`: every value of a query string is a text, which
--- the framework converts to the declared type before it validates it. The
--- default `limit` is a setting of the application, so it is an argument.
---@param default_limit integer
---@return table
function schemas.book_filter(default_limit)
  return {
    author_id = schema.optional(schemas.AuthorId),
    from_year = schema.optional(schemas.Year),
    limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), default_limit),
  }
end

return schemas
