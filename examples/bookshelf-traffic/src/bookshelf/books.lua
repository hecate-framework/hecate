-- The route module of the books, under the prefix `/books`: list, add and
-- show.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")
local problems = require("bookshelf.problems")

local books = {}

--- The route module of the books over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function books.routes(shelf, protect)
  local routes = hecate.routes("books", { prefix = "/books" })

  routes:get("/", {
    name = "books.list",
    summary = "Lists the books, filtered by author or year",
    parameters = { query = schemas.BookFilter },
    responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.list_books(shelf, assert(request.parameters.query))
    end,
  })

  routes:post("/", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = {
      [201] = schemas.Book,
      [409] = problems.DuplicateIsbn,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      return hecate.respond(201, catalogue.add_book(shelf, assert(request.content)))
    end,
  })

  routes:get("/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound },
    action = function(request)
      return catalogue.find_book(shelf, assert(request.parameters.path).id)
    end,
  })

  return routes
end

return books
