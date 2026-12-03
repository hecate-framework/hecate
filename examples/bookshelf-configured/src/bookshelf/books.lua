-- The route module of the books: add, list (with a filter) and show.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local problems = require("bookshelf.problems")
local schemas = require("bookshelf.schemas")

local books = {}

--- The route module of the books over a catalogue.
---@param shelf bookshelf.configured.Store
---@param default_limit integer  the `limit` when the client gives none
---@return hecate.kernel.RouteModule
function books.routes(shelf, default_limit)
  local routes = hecate.routes("books")

  routes:get("/books", {
    name = "books.list",
    summary = "Lists the books, filtered by author or year",
    parameters = { query = schemas.book_filter(default_limit) },
    responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.list_books(shelf, assert(request.parameters.query))
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.find_book(shelf, assert(request.parameters.path).id)
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = {
      [201] = schemas.Book,
      [409] = problems.DuplicateIsbn,
      [422] = hecate.problem.UnprocessableContent,
    },
    action = function(request)
      return hecate.respond(201, catalogue.add_book(shelf, assert(request.content)))
    end,
  })

  return routes
end

return books
