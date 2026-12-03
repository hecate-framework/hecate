-- The schema that refuses a book also describes it to a client. Run it from
-- the project directory: `hecate run tour/contract.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local schemas = require("bookshelf.schemas")

-- `to_json_schema` gives the JSON Schema 2020-12 document of a schema: what
-- the contract tells a client about the `isbn` of a new book.
local emitted = schemas.NewBook:to_json_schema()
print(json.encode(emitted.properties.isbn, { pretty = true, canonical = true }))
-- Prints: {
--   "maxLength": 13,
--   "minLength": 13,
--   "pattern": "^97[89][0-9]+$",
--   "type": "string"
-- }

-- Which properties must a client send?
print(table.concat(emitted.required, " "))
-- Prints: author_id isbn title
