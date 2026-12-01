-- The filter of `GET /books`: a query string is text, the schemas make it
-- typed. Run it from the project directory: `hecate run tour/filter.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/authors", { json = { name = "Jane Austen" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 },
  })
  client:post("/books", {
    json = { title = "Emma", isbn = "9780141439587", author_id = 2, year = 1815 },
  })

  -- No query string: every book, up to the default `limit` of 20.
  print(#client:get("/books"):read_json())
  -- Prints: 2

  -- `from_year=1900` is the text "1900": it becomes the integer 1900.
  local recent = client:get("/books?from_year=1900")
  print(pretty(recent:read_json()))
  -- Prints: [
  --   {
  --     "author_id": 1,
  --     "id": 1,
  --     "isbn": "9780441172719",
  --     "title": "Dune",
  --     "year": 1965
  --   }
  -- ]

  -- Filters combine, and `limit` caps the list.
  print(#client:get("/books?author_id=2&limit=1"):read_json())
  -- Prints: 1

  -- A text that is not a year, and a parameter nobody declared.
  local bad_year = client:get("/books?from_year=abc")
  print(bad_year.status, pretty(bad_year:read_json().errors))
  -- Prints: 422	[
  --   {
  --     "code": "coercion",
  --     "pointer": "/from_year",
  --     "source": "query"
  --   }
  -- ]
  local unknown = client:get("/books?colour=red")
  print(unknown.status, pretty(unknown:read_json().errors))
  -- Prints: 422	[
  --   {
  --     "code": "additional_properties",
  --     "pointer": "/colour",
  --     "source": "query"
  --   }
  -- ]
end)
