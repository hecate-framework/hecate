-- The errors of the domain, as problem details (RFC 9457).
local hecate = require("hecate")

local problems = {}

problems.DuplicateIsbn = hecate.problem.define("DuplicateIsbn", {
  status = 409,
  title = "Duplicate ISBN",
  type = "https://crud.example/problems/duplicate-isbn",
})

problems.UnknownAuthor = hecate.problem.define("UnknownAuthor", {
  status = 422,
  title = "Unknown author",
  type = "https://crud.example/problems/unknown-author",
})

return problems
