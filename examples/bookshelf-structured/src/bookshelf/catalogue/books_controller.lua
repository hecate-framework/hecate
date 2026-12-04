-- The controller of the books: one method per action. The container gives
-- each request a new instance, with its dependencies already set.
local core = require("hecate.core")
local hecate = require("hecate")
local problems = require("bookshelf.catalogue.problems")
local schemas = require("bookshelf.catalogue.schemas")

---@class bookshelf.structured.BooksController : hecate.Controller
---@field catalogue bookshelf.structured.Catalogue  the service of the shelf
---@field shelf_settings { default_limit: integer }  the `shelf` settings
local BooksController = core.class("BooksController", hecate.Controller)

BooksController.prefix = "/books"
-- Field of the controller, name of a binding of the container.
BooksController.dependencies = { catalogue = "catalogue", shelf_settings = "shelf_settings" }

hecate.Controller.route(BooksController, {
  method = "GET", path = "/", name = "books.list", action = "list",
  summary = "Lists the books, filtered by author or year",
  tags = { "books" },
  parameters = { query = schemas.BookFilter },
  responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(BooksController, {
  method = "GET", path = "/{id}", name = "books.show", action = "show",
  summary = "Shows a book",
  tags = { "books" },
  parameters = { path = { id = schemas.BookId } },
  responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(BooksController, {
  method = "POST", path = "/", name = "books.create", action = "create",
  summary = "Adds a book",
  tags = { "books" },
  content = { ["application/json"] = schemas.NewBook },
  responses = {
    [201] = schemas.Book,
    [409] = problems.DuplicateIsbn,
    [422] = hecate.problem.UnprocessableContent,
  },
})

---@param request hecate.Request
function BooksController:list(request)
  local filter = assert(request.parameters.query)
  filter.limit = filter.limit or self.shelf_settings.default_limit
  return self.catalogue:list_books(filter)
end

---@param request hecate.Request
function BooksController:show(request)
  return self.catalogue:find_book(assert(request.parameters.path).id)
end

---@param request hecate.Request
function BooksController:create(request)
  return hecate.respond(201, self.catalogue:add_book(assert(request.content)))
end

core.finalise(BooksController)

return BooksController
