-- Filters around the actions of the bookshelf: authentication and CORS.
-- Run it from the project directory: `hecate run tour/filters.lua`.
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
  local client = test.boot(bookshelf.options())
  local herbert = { json = { name = "Frank Herbert" } }

  -- No token: the filter answers before the action, and before the content
  -- of the request is read.
  local anonymous = client:post("/authors", herbert)
  print(anonymous.status, anonymous.fields:get("WWW-Authenticate"))
  -- Prints: 401	Bearer realm="bookshelf"
  local listing = client:get("/authors")
  print(listing.status, #listing:read_json())
  -- Prints: 200	0

  -- A wrong token is refused the same way.
  local wrong = client:post("/authors", {
    json = herbert.json, fields = { Authorization = "Bearer guess" },
  })
  print(wrong.status, pretty(wrong:read_json()))
  -- Prints: 401	{
  --   "detail": "A bearer token is needed.",
  --   "status": 401,
  --   "title": "Unauthorized",
  --   "type": "about:blank"
  -- }

  -- A known token reaches the action, and the filter says who it saw.
  local bearer = { Authorization = "Bearer s3cret" }
  local created = client:post("/authors", { json = herbert.json, fields = bearer })
  print(created.status, created:read_json().name)
  -- Prints: 201	Frank Herbert
  local me = client:get("/me", { fields = bearer })
  print(me.status, me:read_json().user)
  -- Prints: 200	ada

  -- CORS. A browser asks first, with a preflight request that matches no
  -- declared route (OPTIONS is answered by the router): only a global filter
  -- can answer it.
  local origin = "https://shelf.example"
  local preflight = client:options("/books", {
    fields = { Origin = origin, ["Access-Control-Request-Method"] = "POST" },
  })
  print(preflight.status, preflight.fields:get("Access-Control-Allow-Methods"))
  -- Prints: 204	GET, POST, PUT
  print(preflight.fields:get("Access-Control-Allow-Origin"))
  -- Prints: https://shelf.example

  -- The real request carries the permission in its answer, even a 401.
  local refused = client:post("/books", { json = {}, fields = { Origin = origin } })
  print(refused.status, refused.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 401	https://shelf.example
  local stranger = client:get("/books", { fields = { Origin = "https://evil.example" } })
  print(stranger.status, stranger.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	nil
end)
