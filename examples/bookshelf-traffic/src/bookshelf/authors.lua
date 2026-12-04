-- The route module of the authors, under the prefix `/authors`: add, list,
-- show, and the books of one author (a nested resource).
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local authors = {}

--- The route module of the authors over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function authors.routes(shelf, protect)
  local routes = hecate.routes("authors", { prefix = "/authors" })

  routes:get("/", {
    name = "authors.list",
    summary = "Lists the authors",
    responses = { [200] = schemas.Authors },
    action = function() return shelf.authors end,
  })

  routes:post("/", {
    name = "authors.create",
    summary = "Adds an author",
    content = { ["application/json"] = schemas.NewAuthor },
    responses = { [201] = schemas.Author, [422] = hecate.problem.UnprocessableContent },
    filters = { protect },
    action = function(request)
      return hecate.respond(201, catalogue.add_author(shelf, assert(request.content).name))
    end,
  })

  -- The same resource from a plain HTML form (urlencoded).
  routes:post("/form", {
    name = "authors.create_from_form",
    summary = "Adds an author from an HTML form",
    responses = {
      [201] = schemas.Author,
      [400] = hecate.problem.BadRequest,
      [415] = hecate.problem.UnsupportedMediaType,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      local name = request:read_form({ max_pairs = 10 }):get("name")
      local ok, violations = schemas.NewAuthor:validate({ name = name })
      if not ok then
        local first = assert(violations)[1]
        return hecate.problem.UnprocessableContent({
          detail = "The form field `name` is not valid: " .. first.code .. ".",
        })
      end
      return hecate.respond(201, catalogue.add_author(shelf, assert(name)))
    end,
  })

  routes:get("/{id}", {
    name = "authors.show",
    summary = "Shows an author",
    parameters = { path = { id = schemas.AuthorId } },
    responses = { [200] = schemas.Author, [404] = hecate.problem.NotFound },
    action = function(request)
      return catalogue.find_author(shelf, assert(request.parameters.path).id)
    end,
  })

  -- A nested resource: the books of one author.
  routes:get("/{id}/books", {
    name = "authors.books",
    summary = "Lists the books of an author",
    parameters = { path = { id = schemas.AuthorId } },
    responses = { [200] = schemas.Books, [404] = hecate.problem.NotFound },
    action = function(request)
      local id = assert(request.parameters.path).id
      if not shelf.authors[id] then return catalogue.find_author(shelf, id) end
      return catalogue.list_books(shelf, { author_id = id, limit = 100 })
    end,
  })

  return routes
end

return authors
