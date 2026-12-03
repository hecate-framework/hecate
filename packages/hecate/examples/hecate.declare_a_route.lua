-- One declaration of a route and its schemas: the framework refuses wrong
-- input, answers with a problem, and writes the OpenAPI contract.
local hecate = require("hecate")
local schema = require("hecate.schema")
local http = require("hecate.http")
local json = require("hecate.json")

local Book = schema.object({
  title = schema.string({ min_length = 1 }),
  year = schema.integer({ minimum = 0 }),
})

local books = hecate.routes("books")
books:post("/books", {
  name = "book.create",
  summary = "Adds a book",
  content = { ["application/json"] = Book },
  responses = { [201] = Book, [422] = hecate.problem.UnprocessableContent },
  action = function(request) return hecate.respond(201, request.content) end,
})

local app = hecate.Application({
  routes = { books },
  openapi = { info = { title = "Bookshelf", version = "1.0.0" } },
})
local serve = app:boot()

-- Asks the application in-process, as a client would over the network.
local function post(content)
  local fields = http.Fields()
  fields:add("content-type", "application/json")
  local response = serve(http.Request({
    method = "POST", target = "/books", fields = fields, content = content,
  }))
  return response.status, json.decode(response.content --[[@as string]])
end

local status, body = post('{"title": "Dune", "year": 1965}')
print(status, body.title, body.year)
-- Prints: 201	Dune	1965

status, body = post('{"title": "", "year": "x"}')
print(status, body.title)
-- Prints: 422	Unprocessable Content
for _, violation in ipairs(body.errors) do
  print(violation.pointer, violation.code)
end
-- Prints: /title	min_length
-- /year	type

-- The contract is derived from the same declaration.
local contract = json.decode(app:contract())
local operation = contract.paths["/books"].post
print(contract.openapi, operation.operationId)
-- Prints: 3.1.0	book.create
print(operation.requestBody.content["application/json"].schema.required[1])
-- Prints: title
