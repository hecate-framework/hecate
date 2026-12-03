-- What the schemas of bookshelf refuse, and what the client reads. Run it
-- from the project directory: `hecate run tour/violations.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local schemas = require("bookshelf.schemas")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A schema alone: `validate` returns every violation, not only the first.
local content = { title = "", isbn = "12345", author_id = 1, year = 1200 }
local ok, violations = schemas.NewBook:validate(content)
print(ok, #assert(violations))
-- Prints: false	4
for _, violation in ipairs(assert(violations)) do
  print(violation.path, violation.code, violation.message)
  -- Prints: /isbn	min_length	the string is shorter than 13
  -- /isbn	pattern	the string does not match the pattern
  -- /title	min_length	the string is shorter than 1
  -- /year	minimum	the value is less than 1450
end

reactor.run(function()
  -- The client sends requests to the application without a socket.
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })

  -- The same content, sent to the route: the framework answers the 422.
  local refused = client:post("/books", { json = content })
  print(refused.status, refused.fields:get("Content-Type"))
  -- Prints: 422	application/problem+json
  print(pretty(refused:read_json()))
  -- Prints: {
  --   "detail": "The request content does not conform to the contract.",
  --   "errors": [
  --     {
  --       "code": "min_length",
  --       "pointer": "/isbn",
  --       "source": "content"
  --     },
  --     {
  --       "code": "pattern",
  --       "pointer": "/isbn",
  --       "source": "content"
  --     },
  --     {
  --       "code": "min_length",
  --       "pointer": "/title",
  --       "source": "content"
  --     },
  --     {
  --       "code": "minimum",
  --       "pointer": "/year",
  --       "source": "content"
  --     }
  --   ],
  --   "status": 422,
  --   "title": "Unprocessable Content",
  --   "type": "about:blank"
  -- }

  -- Content that conforms reaches the action; the answer is the book.
  local added = client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(added.status, pretty(added:read_json()))
  -- Prints: 201	{
  --   "author_id": 1,
  --   "id": 1,
  --   "isbn": "9780441172719",
  --   "title": "Dune"
  -- }
end)
