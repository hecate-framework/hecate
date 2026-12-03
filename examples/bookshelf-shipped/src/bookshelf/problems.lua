-- The errors of the domain, as problem details (RFC 9457).
local hecate = require("hecate")

local problems = {}

--- A book with this ISBN is already on the shelf.
problems.DuplicateIsbn = hecate.problem.define("DuplicateIsbn", {
  status = 409,
  title = "Duplicate ISBN",
  type = "https://bookshelf.example/problems/duplicate-isbn",
})

--- A book names an author that does not exist.
problems.UnknownAuthor = hecate.problem.define("UnknownAuthor", {
  status = 422,
  title = "Unknown author",
  type = "https://bookshelf.example/problems/unknown-author",
})

return problems
