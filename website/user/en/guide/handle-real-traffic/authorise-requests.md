---
description: Decide who may do what with hecate.security - required scopes and policies in the Authorisation filter, the order of filters, and the security schemes of the OpenAPI document.
order: 20
---

# Authorise requests

*The caller is known. May they do this?*

[Authentication](../../reference/glossary.md#security) says who the caller is.
[Authorisation](../../reference/glossary.md#security) decides whether they may do what they ask. In hecate it is a
second filter, code that runs around the action, after the authentication filter.

## Require scopes, apply a policy

A [scope](../../reference/glossary.md#security) is a named permission granted to the principal, the authenticated
identity. A [policy](../../reference/glossary.md#security) is a function that looks at the principal and the request.

<!-- example: packages/security/examples/hecate.security.Authorisation.lua -->
```lua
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
```

`security.Authorisation` takes `scopes`, a `policy`, or both. It needs every listed scope first, then asks the policy.
Only the value `true` grants: a forgotten `return` refuses.

| Case | Status |
|---|---|
| no principal | `401` |
| a scope is missing | `403`, `insufficient_scope` with a token, no challenge with a session |
| the policy does not grant | `403` |

A policy runs before the inputs are validated: `request.parameters.path` holds the decoded path parameters, as
strings, and the query, field and cookie parameters are not filled yet. Never compare `request.path` to decide: it is
not decoded. A policy
may suspend, for example to ask the database who owns the shelf.

## Keep the order right

The authentication filter must come first, because it sets `request.principal`. Use one authentication filter per route.

Remember that a `filters` list on a route replaces the default filters of its route module. Name the authentication
filter again, as the example does.

## Declare the schemes in the contract

Clients learn how to authenticate from the
[OpenAPI document](../make-it-serious/serve-and-export-the-contract.md). Give it the *security schemes*, and name them
in the `security` field of each protected route.

<!-- example: packages/security/examples/hecate.security.BearerAuthentication.security_scheme.lua -->
```lua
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
```

`security_scheme()` of each authentication filter returns the object to declare. Each entry of `security` maps a scheme
name to a list of scopes. A name that `security_schemes` does not declare is refused when the document is built.

The field installs no filter, and no filter fills it. Keep the two in step: a test of each protected route, without
credential, is a cheap way to do it.

## Going further

- [Accept bearer tokens](use-bearer-tokens.md) and [Sign users in with sessions](use-sessions.md): the two ways to set
  the principal.
- [Serve and export the contract](../make-it-serious/serve-and-export-the-contract.md): publish the document.
- The [code reference](../../reference/security/index.md) of `hecate.security`.
