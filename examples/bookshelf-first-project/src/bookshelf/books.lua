-- The route module of the books: add, list and show, over a store that lives
-- in memory. Replace the store with a database when the project needs one.
local hecate = require("hecate")
local schemas = require("bookshelf.schemas")

local books = {}

---@class bookshelf.Store
---@field next_id integer  the id of the last book added
---@field by_id table<integer, table>  the books, by id

--- A new, empty store.
---@return bookshelf.Store
function books.store()
  return { next_id = 0, by_id = {} }
end

--- The route module of the books over `store`.
---@param store bookshelf.Store
---@return hecate.kernel.RouteModule
function books.routes(store)
  local routes = hecate.routes("books")

  routes:get("/books", {
    name = "books.list",
    summary = "Lists the books",
    responses = { [200] = schemas.Books },
    action = function()
      local list = {}
      for id = 1, store.next_id do list[#list + 1] = store.by_id[id] end
      return list
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      local book = store.by_id[assert(request.parameters.path).id]
      if not book then return hecate.problem.NotFound({ detail = "no such book" }) end
      return book
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = { [201] = schemas.Book, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      store.next_id = store.next_id + 1
      local content = assert(request.content)
      local book = { id = store.next_id, title = content.title, author = content.author }
      store.by_id[book.id] = book
      return hecate.respond(201, book)
    end,
  })

  return routes
end

return books
