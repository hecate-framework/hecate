-- The route module of the authors: add and list.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local authors = {}

--- The route module of the authors over a catalogue.
---@param shelf bookshelf.configured.Store
---@return hecate.kernel.RouteModule
function authors.routes(shelf)
  local routes = hecate.routes("authors")

  routes:get("/authors", {
    name = "authors.list",
    summary = "Lists the authors",
    responses = { [200] = schemas.Authors },
    action = function() return shelf.authors end,
  })

  routes:post("/authors", {
    name = "authors.create",
    summary = "Adds an author",
    content = { ["application/json"] = schemas.NewAuthor },
    responses = { [201] = schemas.Author, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return hecate.respond(201, catalogue.add_author(shelf, assert(request.content).name))
    end,
  })

  return routes
end

return authors
