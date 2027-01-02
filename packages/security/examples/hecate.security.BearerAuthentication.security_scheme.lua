-- Declare the security schemes in the OpenAPI document, and name them in the
-- `security` field of the routes they protect.
local hecate = require("hecate")
local json = require("hecate.json")
local security = require("hecate.security")

local authentication = security.BearerAuthentication({
  verify = function() return nil end,
})
local sessions = security.Sessions({ store = security.MemorySessionStore() })

local books = hecate.routes("books")

books:post("/books", {
  name = "book.add",
  filters = {
    authentication,
    security.Authorisation({ scopes = { "books.write" } }),
  },
  -- The contract: declaring it installs no filter.
  security = { { bearer = { "books.write" } } },
  action = function() return nil end,
})

books:get("/me", {
  name = "account.me",
  filters = { security.SessionAuthentication({ sessions = sessions }) },
  security = { { session = json.array() } },
  action = function() return nil end,
})

local app = hecate.Application({
  routes = { books },
  openapi = {
    info = { title = "bookshelf", version = "1.0.0" },
    security_schemes = {
      bearer = authentication:security_scheme(),
      session = sessions:security_scheme(),
    },
  },
})
app:boot()

local document = json.decode(app:contract())
local schemes = document.components.securitySchemes
print(schemes.bearer.type, schemes.bearer.scheme)
-- Prints: http	bearer
print(schemes.session.type, schemes.session["in"], schemes.session.name)
-- Prints: apiKey	cookie	__Host-session
print(json.encode(document.paths["/books"].post.security))
-- Prints: [{"bearer":["books.write"]}]
