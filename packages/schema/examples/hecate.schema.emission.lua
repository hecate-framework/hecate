-- One declaration, and the JSON Schema document it emits. Each constructor of
-- the reference maps to a keyword: optional leaves a property out of
-- `required`, `enumeration` becomes `enum`, `array` takes `maxItems`.
local json = require("hecate.json")
local schema = require("hecate.schema")

local book = schema.object({
  title = schema.string({ min_length = 1, max_length = 200 }),
  year = schema.optional(schema.integer({ minimum = 1450 })),
  genre = schema.enumeration({ "novel", "essay" }),
  tags = schema.array(schema.string(), { max_items = 5 }),
})

print(json.encode(book:to_json_schema(), { pretty = true, canonical = true }))
-- Prints: {
--   "$schema": "https://json-schema.org/draft/2020-12/schema",
--   "additionalProperties": false,
--   "properties": {
--     "genre": {
--       "enum": [
--         "novel",
--         "essay"
--       ]
--     },
--     "tags": {
--       "items": {
--         "type": "string"
--       },
--       "maxItems": 5,
--       "type": "array"
--     },
--     "title": {
--       "maxLength": 200,
--       "minLength": 1,
--       "type": "string"
--     },
--     "year": {
--       "minimum": 1450,
--       "type": "integer"
--     }
--   },
--   "required": [
--     "genre",
--     "tags",
--     "title"
--   ],
--   "type": "object"
-- }
