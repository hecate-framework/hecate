-- The routes of the catalogue.
local hecate = require("hecate")
local problems = require("crud.problems")
local schemas = require("crud.schemas")

local invalid = hecate.problem.UnprocessableContent
local not_found = hecate.problem.NotFound
local by_id = { id = schemas.Id }

--- The route module over `catalogue`, a function that returns the service (it
--- is asked at each request, so that a contract needs no database).
---@param catalogue fun(): crud.Catalogue
return function(catalogue)
  local routes = hecate.routes("catalogue")

  routes:post("/authors", {
    name = "authors.create",
    summary = "Adds an author, with their books",
    content = { ["application/json"] = schemas.NewAuthor },
    responses = {
      [201] = schemas.Author,
      [409] = problems.DuplicateIsbn,
      [422] = invalid,
    },
    action = function(request)
      local author = catalogue():add_author(request.content)
      return hecate.respond(201, author)
    end,
  })

  routes:get("/authors/{id}", {
    name = "authors.show",
    summary = "Shows an author and their books",
    parameters = { path = by_id },
    responses = { [200] = schemas.Author, [404] = not_found, [422] = invalid },
    action = function(request)
      return catalogue():find_author(request.parameters.path.id)
    end,
  })

  routes:get("/books", {
    name = "books.list",
    summary = "Lists a page of the books",
    parameters = { query = schemas.Page },
    responses = { [200] = schemas.Books, [422] = invalid },
    action = function(request)
      local page = request.parameters.query
      return catalogue():list_books(page.limit or 20, page.offset or 0)
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = {
      [201] = schemas.Book,
      [409] = problems.DuplicateIsbn,
      [422] = invalid,
    },
    action = function(request)
      return hecate.respond(201, catalogue():add_book(request.content))
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = by_id },
    responses = { [200] = schemas.Book, [404] = not_found, [422] = invalid },
    action = function(request)
      return catalogue():find_book(request.parameters.path.id)
    end,
  })

  routes:patch("/books/{id}", {
    name = "books.change",
    summary = "Changes a book",
    parameters = { path = by_id },
    content = { ["application/json"] = schemas.BookChanges },
    responses = { [200] = schemas.Book, [404] = not_found, [422] = invalid },
    action = function(request)
      local id = request.parameters.path.id
      return catalogue():change_book(id, request.content)
    end,
  })

  routes:delete("/books/{id}", {
    name = "books.remove",
    summary = "Removes a book",
    parameters = { path = by_id },
    responses = { [204] = true, [404] = not_found, [422] = invalid },
    action = function(request)
      catalogue():remove_book(request.parameters.path.id)
      return hecate.respond(204)
    end,
  })

  return routes
end
