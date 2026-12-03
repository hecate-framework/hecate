-- The feature module of the catalogue: its services and its controllers, in
-- one table that the application lists.
local Catalogue = require("bookshelf.catalogue.service")
local AuthorsController = require("bookshelf.catalogue.authors_controller")
local BooksController = require("bookshelf.catalogue.books_controller")

---@type hecate.kernel.FeatureModule
local catalogue = {
  name = "catalogue",
  -- One catalogue for the process: books and authors live in it.
  services = function(container)
    container:bind("catalogue", Catalogue, { lifetime = "singleton" })
  end,
  routes = { AuthorsController, BooksController },
}

return catalogue
