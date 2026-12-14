-- How the bookshelf routes requests: the route table, which route wins, the
-- 404 and 405 answers, and URLs built from route names. Run it from the
-- project directory: `hecate run tour/routes.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local client, application = test.boot(bookshelf.options())
  local router = assert(application.router)

  -- The route table: what the application declared, compiled at boot.
  for _, route in ipairs(assert(application.entries)) do
    print(("%-6s %-22s %s"):format(route.method, route.path, route.name))
    -- Prints: GET    /health                health.check
    -- GET    /me                    me.show
    -- GET    /authors               authors.list
    -- POST   /authors               authors.create
    -- POST   /authors/form          authors.create_from_form
    -- GET    /authors/{id}          authors.show
    -- GET    /authors/{id}/books    authors.books
    -- GET    /books                 books.list
    -- POST   /books                 books.create
    -- GET    /books/{id}            books.show
    -- GET    /books/export          books.export
    -- POST   /books/import          books.import
    -- PUT    /books/{id}/cover      books.cover.put
    -- GET    /books/{id}/cover      books.cover.get
    -- GET    /books/{id}/details    books.details
  end

  -- Which route serves a request? The router answers with a match.
  local function which(method, path)
    local match = router:match(method, path)
    if match.status == 200 then
      return ("%s %s -> %s %s"):format(method, path, match.route.name, json.encode(match.parameters, { canonical = true }))
    end
    return ("%s %s -> %d %s"):format(method, path, match.status, match.allow and table.concat(match.allow, ", ") or "-")
  end
  print(which("GET", "/books/export"))
  -- Prints: GET /books/export -> books.export {}
  print(which("GET", "/books/42"))
  -- Prints: GET /books/42 -> books.show {"id":"42"}
  print(which("GET", "/books/42/cover"))
  -- Prints: GET /books/42/cover -> books.cover.get {"id":"42"}
  print(which("DELETE", "/books/42"))
  -- Prints: DELETE /books/42 -> 405 GET, HEAD, OPTIONS
  print(which("GET", "/shelves"))
  -- Prints: GET /shelves -> 404 -

  -- The same answers, as a client sees them.
  local missing = client:get("/shelves")
  print(missing.status, pretty(missing:read_json()))
  -- Prints: 404	{
  --   "detail": "No resource matches the request target.",
  --   "status": 404,
  --   "title": "Not Found",
  --   "type": "about:blank"
  -- }
  local refused = client:delete("/books/42")
  print(refused.status, refused.fields:get("Allow"))
  -- Prints: 405	GET, HEAD, OPTIONS
  local options = client:options("/books/42")
  print(options.status, options.fields:get("Allow"))
  -- Prints: 204	GET, HEAD, OPTIONS

  -- Reverse routing: the path of a named route.
  print(router:url_for("authors.books", { id = 2 }))
  -- Prints: /authors/2/books
  print(router:url_for("books.cover.get", { id = 7 }))
  -- Prints: /books/7/cover
end)
