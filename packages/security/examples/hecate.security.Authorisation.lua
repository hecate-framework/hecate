-- Authorisation: a required scope, then a policy on who owns the shelf.
local hecate = require("hecate")
local http = require("hecate.http")
local schema = require("hecate.schema")
local security = require("hecate.security")

-- Opaque test tokens keep the example short; `verify` may use any scheme
-- that ends in a principal or nil.
local principals = {
  reader = security.Principal({ subject = "ada" }),
  writer = security.Principal({ subject = "ada",
    scopes = { "books.write" } }),
  impostor = security.Principal({ subject = "gr%61ce",
    scopes = { "books.write" } }),
}

local authentication = security.BearerAuthentication({
  realm = "bookshelf",
  verify = function(token) return principals[token] end,
})

local writes = security.Authorisation({
  realm = "bookshelf",
  scopes = { "books.write" },
})

-- A policy reads the principal and the request. Only `true` grants.
local own_shelf = security.Authorisation({
  policy = function(principal, request)
    -- The decoded value the action receives, never the raw `request.path`.
    return request.parameters.path.owner == principal.subject
  end,
})

local shelves = hecate.routes("shelves", { filters = { authentication } })

shelves:put("/shelves/{owner}", {
  name = "shelf.replace",
  parameters = { path = { owner = schema.string() } },
  -- A `filters` list replaces the default ones of the module: name the
  -- authentication again, first.
  filters = { authentication, writes, own_shelf },
  action = function() return nil end,
})

local serve = hecate.Application({ routes = { shelves } }):boot()

local function put(token, target)
  return serve(http.Request({
    method = "PUT", target = target,
    fields = http.Fields({ Authorization = "Bearer " .. token }),
  }))
end

print(put("writer", "/shelves/ada").status)
-- Prints: 200

local response = put("reader", "/shelves/ada")
print(response.status)
-- Prints: 403
print(response.fields:get("WWW-Authenticate"):match('error="[^"]*"'))
-- Prints: error="insufficient_scope"

-- The scope is there, the policy refuses.
print(put("writer", "/shelves/grace").status)
-- Prints: 403

-- A path that spells the subject is not the same owner: it decodes to grace.
print(put("impostor", "/shelves/gr%61ce").status)
-- Prints: 403
