-- The schemas of the statistics feature.
local schema = require("hecate.schema")

local schemas = {}

schemas.AuthorStatistics = schema.object({
  author_id = schema.integer({ minimum = 1 }),
  name = schema.string(),
  books = schema.integer({ minimum = 0 }),
})

schemas.Statistics = schema.object({
  authors = schema.integer({ minimum = 0 }),
  books = schema.integer({ minimum = 0 }),
  per_author = schema.array(schemas.AuthorStatistics),
})

return schemas
