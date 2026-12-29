-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

-- the columns are 32-bit integers: a larger id is refused, not sent
schemas.Id = schema.integer({ minimum = 1, maximum = 2147483647 })

local Title = schema.string({ min_length = 1, max_length = 120 })
local Isbn = schema.string({
  pattern = "^97[89]%d+$",
  min_length = 13,
  max_length = 13,
})
local Year = schema.integer({ minimum = 1450, maximum = 2100 })

local NewAuthorBook = schema.object({
  title = Title,
  isbn = Isbn,
  published = Year,
})

schemas.NewAuthor = schema.object({
  name = schema.string({ min_length = 1, max_length = 80 }),
  books = schema.optional(schema.array(NewAuthorBook, { max_items = 100 })),
})

schemas.NewBook = schema.object({
  title = Title,
  isbn = Isbn,
  published = Year,
  author_id = schemas.Id,
})

schemas.BookChanges = schema.object({
  title = schema.optional(Title),
  published = schema.optional(Year),
})

schemas.Book = schema.object({
  id = schemas.Id,
  title = schema.string(),
  isbn = schema.string(),
  published = schema.integer(),
  author_id = schemas.Id,
})

schemas.Books = schema.array(schemas.Book)

schemas.Author = schema.object({
  id = schemas.Id,
  name = schema.string(),
  books = schemas.Books,
})

schemas.Page = {
  limit = schema.optional(schema.integer({ minimum = 1, maximum = 100 })),
  offset = schema.optional(schema.integer({ minimum = 0 })),
}

return schemas
