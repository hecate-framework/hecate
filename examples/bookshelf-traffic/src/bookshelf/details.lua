-- The route module of `GET /books/{id}/details`: a book with what another
-- service knows about its ISBN. Its services come from the container of the
-- request.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local details = {}

--- The route module of the details.
---@return hecate.kernel.RouteModule
function details.routes()
  local routes = hecate.routes("details")

  routes:get("/books/{id}/details", {
    name = "books.details",
    summary = "Shows a book with the details another service knows",
    parameters = { path = { id = schemas.BookId } },
    responses = {
      [200] = schemas.BookDetails,
      [404] = hecate.problem.NotFound,
      [502] = hecate.problem.BadGateway,
      [504] = hecate.problem.GatewayTimeout,
    },
    action = function(request)
      local id = assert(request.parameters.path).id
      local shelf = request.services:resolve("shelf")
      local book = shelf.books[id]
      if book == nil then return catalogue.find_book(shelf, id) end
      request.services:resolve("audit"):note(("details of book %d"):format(id))
      local found, reason = request.services:resolve("enrichment"):lookup(book.isbn)
      if found == nil and reason == "timeout" then
        return hecate.problem.GatewayTimeout({ detail = "The lookup service is too slow." })
      elseif found == nil and reason ~= "unknown" then
        return hecate.problem.BadGateway({ detail = "The lookup service failed: " .. reason .. "." })
      end
      found = found or {}
      return {
        book = book,
        pages = found.pages,
        publisher = found.publisher,
        subjects = found.subjects or {},
      }
    end,
  })

  return routes
end

return details
