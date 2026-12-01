-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

schemas.NewBook = schema.object({
  title = schema.string({ min_length = 1, max_length = 120 }),
  author = schema.string({ min_length = 1, max_length = 80 }),
})

schemas.BookId = schema.integer()

schemas.Book = schema.object({
  id = schemas.BookId,
  title = schema.string(),
  author = schema.string(),
})

schemas.Books = schema.array(schemas.Book)

return schemas
