-- Two rules of the domain, broken: the same ISBN twice, and a book of an
-- author who does not exist. Run it from the project directory:
-- `hecate run tour/domain_errors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local problems = require("bookshelf.problems")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A problem class is declared once, in `problems.lua`. It has a stable code.
print(problems.DuplicateIsbn.code)
-- Prints: app.problem.DuplicateIsbn

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })
  local dune = { title = "Dune", isbn = "9780441172719", author_id = 1 }
  client:post("/books", { json = dune })

  -- The same ISBN a second time: the domain raises DuplicateIsbn.
  local duplicate = client:post("/books", { json = dune })
  print(duplicate.status, duplicate.fields:get("Content-Type"))
  -- Prints: 409	application/problem+json
  print(pretty(duplicate:read_json()))
  -- Prints: {
  --   "detail": "A book with this ISBN is already on the shelf.",
  --   "isbn": "9780441172719",
  --   "status": 409,
  --   "title": "Duplicate ISBN",
  --   "type": "https://bookshelf.example/problems/duplicate-isbn"
  -- }

  -- The refusal changed nothing: the shelf still holds one book.
  print(#client:get("/books"):read_json())
  -- Prints: 1

  -- A book of author 7, who does not exist: the domain raises UnknownAuthor.
  local stranger = { title = "Emma", isbn = "9780141439587", author_id = 7 }
  local unknown = client:post("/books", { json = stranger })
  print(unknown.status, pretty(unknown:read_json()))
  -- Prints: 422	{
  --   "author_id": 7,
  --   "detail": "No author has this id.",
  --   "status": 422,
  --   "title": "Unknown author",
  --   "type": "https://bookshelf.example/problems/unknown-author"
  -- }
end)
