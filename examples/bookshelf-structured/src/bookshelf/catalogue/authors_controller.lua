-- The controller of the authors: add and list.
local core = require("hecate.core")
local hecate = require("hecate")
local schemas = require("bookshelf.catalogue.schemas")

---@class bookshelf.structured.AuthorsController : hecate.Controller
---@field catalogue bookshelf.structured.Catalogue  the service of the shelf
local AuthorsController = core.class("AuthorsController", hecate.Controller)

AuthorsController.prefix = "/authors"
AuthorsController.dependencies = { catalogue = "catalogue" }

hecate.Controller.route(AuthorsController, {
  method = "GET", path = "/", name = "authors.list", action = "list",
  summary = "Lists the authors",
  tags = { "authors" },
  responses = { [200] = schemas.Authors },
})
hecate.Controller.route(AuthorsController, {
  method = "POST", path = "/", name = "authors.create", action = "create",
  summary = "Adds an author",
  tags = { "authors" },
  content = { ["application/json"] = schemas.NewAuthor },
  responses = { [201] = schemas.Author, [422] = hecate.problem.UnprocessableContent },
})

function AuthorsController:list()
  return self.catalogue:authors()
end

---@param request hecate.Request
function AuthorsController:create(request)
  return hecate.respond(201, self.catalogue:add_author(assert(request.content).name))
end

core.finalise(AuthorsController)

return AuthorsController
