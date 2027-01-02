---
description: Décider qui a le droit de faire quoi avec hecate.security - portées requises et politiques dans le filtre Authorisation, ordre des filtres et schémas de sécurité du document OpenAPI.
order: 20
source_hash: 42bbff2f0cdfc15c
---

# Autoriser les requêtes

*L’appelant est connu. A-t-il le droit de faire ceci ?*

L’[authentification](../../reference/glossary.md#security) dit qui est l’appelant.
L’[autorisation](../../reference/glossary.md#security) décide s’il a le droit de faire ce qu’il demande. Dans hecate,
c’est un second filtre, du code qui s’exécute autour de l’action, après le filtre d’authentification.

## Exiger des portées, appliquer une politique

Une [portée](../../reference/glossary.md#security) (*scope*) est une permission nommée accordée au principal, l’identité
authentifiée. Une [politique](../../reference/glossary.md#security) (*policy*) est une fonction qui examine le principal
et la requête.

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

`security.Authorisation` prend `scopes`, une `policy`, ou les deux. Il exige d’abord toutes les portées de la liste, puis
interroge la politique. Seule la valeur `true` accorde : un `return` oublié refuse.

| Cas | Statut |
|---|---|
| aucun principal | `401` |
| une portée manque | `403`, `insufficient_scope` avec un jeton, aucun défi avec une session |
| la politique n’accorde pas | `403` |

Une politique s’exécute avant la validation des entrées. `request.parameters.path` contient les paramètres de
chemin décodés, sous forme de chaînes ; ceux de la requête (query), des champs et des cookies ne sont pas encore
remplis. Ne décidez jamais en comparant `request.path` : il n’est pas décodé.
Une politique peut suspendre, par exemple pour demander à la base de données à qui appartient le rayon.

## Respecter l’ordre

Le filtre d’authentification doit venir en premier, parce qu’il renseigne `request.principal`. Utilisez un seul filtre
d’authentification par route.

Rappelez-vous qu’une liste `filters` sur une route remplace les filtres par défaut de son module de routes. Nommez de
nouveau le filtre d’authentification, comme le fait l’exemple.

## Déclarer les schémas de sécurité dans le contrat

Les clients apprennent comment s’authentifier dans le
[document OpenAPI](../make-it-serious/serve-and-export-the-contract.md). Donnez-lui les *schémas de sécurité*
(*security schemes*), et nommez-les dans le champ `security` de chaque route protégée.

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

`security_scheme()` de chaque filtre d’authentification renvoie l’objet à déclarer. Chaque entrée de `security` associe
un nom de schéma de sécurité à une liste de portées. Un nom que `security_schemes` ne déclare pas est refusé à la
construction du document.

Le champ n’installe aucun filtre, et aucun filtre ne le remplit. Gardez les deux en accord : un test de chaque route
protégée, sans identifiant, est un moyen peu coûteux d’y parvenir.

## Pour aller plus loin

- [Accepter des jetons porteurs](use-bearer-tokens.md) et
  [Connecter les utilisateurs avec des sessions](use-sessions.md) : les deux façons de renseigner le principal.
- [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) : publier le document.
- La [référence de code](../../reference/security/index.md) de `hecate.security`.
