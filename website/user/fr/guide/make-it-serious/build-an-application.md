---
description: Construire une application avec hecate.Application - des modules de fonctionnalité qui regroupent contrôleurs et modules de routes, des réponses avec hecate.respond, les échecs comme problèmes, et le démarrage de l’application.
order: 6
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Construire une application avec des modules de fonctionnalité

Ce guide montre comment assembler une application avec `hecate.Application` : regrouper les routes de chaque
fonctionnalité dans un [module de fonctionnalité](../../reference/glossary.md#object-model-and-architecture) (*feature
module*), répondre avec `hecate.respond`, signaler les échecs comme des
[détails de problème](../../../../../user/en/guide/make-it-serious/map-domain-errors-to-problem-details/) (*problem details*) et démarrer le résultat. Il suppose que vous savez [acheminer les requêtes](../handle-real-traffic/route-requests.md).

## Déclarer les routes d’une fonctionnalité {#declare-the-routes-of-a-feature}

Une fonctionnalité déclare ses routes selon l’un de ces deux styles, et un module peut contenir les deux :

- un **contrôleur** (*controller*), une classe qui étend `hecate.Controller`, avec une méthode par action ;
- un **module de routes** (*route module*), créé par `hecate.routes(name)`, avec `get`, `post` et les autres verbes.

La requête atteint une action une fois que le répartiteur a validé les paramètres de chemin et le contenu selon les
schémas de la route : l’action lit donc `request.parameters.path` et `request.content` comme des valeurs déjà
valides.

## Répondre depuis une action {#answer-from-an-action}

- Retournez une table (ou toute valeur que le schéma de réponse accepte) : la réponse est `200` avec un corps JSON.
- Retournez `hecate.respond(status, body)` pour un autre statut, comme `201`.
- Retournez un problème, ou levez-le à n’importe quelle profondeur, pour répondre `application/problem+json`.

## Regrouper les fonctionnalités et démarrer {#group-the-features-and-boot}

Passez une entrée par fonctionnalité dans l’option `modules`. Chaque entrée a un `name`, ses `routes` et
éventuellement des `filters` (voir [Filtres](../handle-real-traffic/filters.md)). `app:boot()` construit la table de routes, compose les
chaînes et retourne la fonction qui sert une requête, ce que l’exemple appelle :

<!-- example: packages/hecate/examples/hecate.Application.feature_modules.lua -->
```lua
-- An application built from feature modules: each module groups the routes
-- of one feature (a controller or a route module), answers with
-- `hecate.respond` and reports failures as problems (RFC 9457).
local core = require("hecate.core")
local http = require("hecate.http")
local schema = require("hecate.schema")
local hecate = require("hecate")

local Book = schema.object({ id = schema.integer(), title = schema.string() })
local NewBook = schema.object({ title = schema.string({ min_length = 1 }) })

-- Feature "catalogue": a controller, the declaration style with a class.
local Books = core.class("Books", hecate.Controller)
hecate.Controller.route(Books, {
  method = "POST", path = "/books", name = "book.create", action = "create",
  content = { ["application/json"] = NewBook },
  responses = { [201] = Book, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(Books, {
  method = "GET", path = "/books/{id}", name = "book.show", action = "show",
  parameters = { path = { id = schema.integer() } },
  responses = { [200] = Book, [404] = hecate.problem.NotFound },
})

local books, last_id = {}, 0

function Books:create(request)
  last_id = last_id + 1
  books[last_id] = { id = last_id, title = assert(request.content).title }
  -- A status other than 200 goes through `hecate.respond`.
  return hecate.respond(201, books[last_id])
end

function Books:show(request)
  local book = books[assert(request.parameters.path).id]
  -- Returning a problem answers application/problem+json.
  if book == nil then return hecate.problem.NotFound { detail = "No such book." } end
  return book
end
core.finalise(Books)

-- Feature "health": a route module, the lightweight declaration style.
local health = hecate.routes("health")
health:get("/health", {
  name = "health.check",
  responses = { [200] = schema.object({ status = schema.string() }) },
  action = function() return { status = "ok" } end,
})

local app = hecate.Application({
  modules = {
    { name = "catalogue", routes = { Books } },
    { name = "health", routes = { health } },
  },
})
local serve = app:boot()

local function call(method, target)
  return serve(http.Request({ method = method, target = target, fields = http.Fields() }))
end

print(call("GET", "/health").status)
-- Prints: 200
print(call("GET", "/books/7").status)
-- Prints: 404
print(call("GET", "/books/abc").status)
-- Prints: 422
```

Pour servir sur le réseau, appelez plutôt `app:serve()` (voir [Servir HTTP](../handle-real-traffic/serve-http.md)), et pour exporter le
contrat, voir [Servir et exporter le contrat](serve-and-export-the-contract.md).
