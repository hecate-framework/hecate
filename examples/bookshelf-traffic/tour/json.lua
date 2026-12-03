-- What `hecate.json` keeps and what it refuses, on the data of the
-- bookshelf. Run it from the project directory: `hecate run tour/json.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

-- A book as another system sends it: a big identifier, a price with a
-- fraction, a rating that happens to be whole, a missing subtitle and no tags.
local text = [[{"id":9007199254740993,"title":"Dune","price":12.5,]]
  .. [["rating":4.0,"subtitle":null,"tags":[]}]]
local book = json.decode(text)

-- Integers and floats stay apart. The identifier is above 2^53, where a
-- double cannot tell two neighbouring integers apart: it stays an integer.
print(math.type(book.id), math.type(book.price), math.type(book.rating))
-- Prints: integer	float	float
print(("%d"):format(book.id), ("%.0f"):format(book.id + 0.0))
-- Prints: 9007199254740993	9007199254740992

-- The text goes back out as it came in: 4.0 is still a float.
print(json.encode(book, { pretty = true, canonical = true }))
-- Prints: {
--   "id": 9007199254740993,
--   "price": 12.5,
--   "rating": 4.0,
--   "subtitle": null,
--   "tags": [],
--   "title": "Dune"
-- }

-- `null` is a value, not an absence: the key is there and holds `json.null`.
print(book.subtitle == json.null, book.subtitle == nil, rawget(book, "subtitle") ~= nil)
-- Prints: true	false	true

-- `[]` and `{}` are both an empty table in Lua. The decoder marks each one,
-- so that an empty list is written back as a list.
print(json.is_array(book.tags), json.encode(book.tags))
-- Prints: true	[]

-- A table you build has no mark. An empty one is written as an object.
print(json.encode({ title = "Dune", tags = {} }, { canonical = true }))
-- Prints: {"tags":{},"title":"Dune"}
print(json.encode({ title = "Dune", tags = json.array() }, { canonical = true }))
-- Prints: {"tags":[],"title":"Dune"}

-- The same book through the API: the schema represents it, `encode` writes it.
reactor.run(function()
  local client = test.boot(bookshelf.options())
  local bearer = { Authorization = "Bearer s3cret" }
  client:post("/authors", { json = { name = "Frank Herbert" }, fields = bearer })
  local added = client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 },
    fields = bearer,
  })
  print(added.status, json.encode(added:read_json(), { pretty = true, canonical = true }))
  -- Prints: 201	{
  --   "author_id": 1,
  --   "id": 1,
  --   "isbn": "9780441172719",
  --   "title": "Dune",
  --   "year": 1965
  -- }
end)

-- A file to import, with a trailing comma on line 3. The error says what,
-- where in bytes, and where in lines and columns.
local file = '[\n  {"title": "Dune"},\n  {"title": "Emma",},\n  {"title": "Persuasion"}\n]'
local ok, err = pcall(json.decode, file)
print(ok, err.context.reason, err.context.offset, err.context.line, err.context.column)
-- Prints: false	syntax	42	3	20
local wrong = file:match("^[^\n]*\n[^\n]*\n([^\n]*)")
print(wrong)
-- Prints:   {"title": "Emma",},
print((" "):rep(err.context.column - 1) .. "^")
-- Prints:                    ^

-- Text that RFC 8259 allows but parsers disagree on is refused: two members
-- of one name, and a number no double can hold.
for _, doubtful in ipairs({ '{"isbn":"1","isbn":"2"}', '{"pages":1e999}' }) do
  local _, refused = pcall(json.decode, doubtful)
  print(doubtful, refused.context.reason)
  -- Prints: {"isbn":"1","isbn":"2"}	duplicate_member_name
  -- {"pages":1e999}	number_out_of_range
end

-- A request body is untrusted: bound its depth and its size.
local deep = ("["):rep(50) .. ("]"):rep(50)
local _, too_deep = pcall(json.decode, deep, { max_depth = 10 })
print(too_deep.context.reason)
-- Prints: depth_limit
local _, too_big = pcall(json.decode, file, { max_size = 20 })
print(too_big.context.reason)
-- Prints: size_limit
