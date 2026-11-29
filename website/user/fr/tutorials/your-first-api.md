---
title: Votre première API
description: Exécuter l’exemple hello, appeler ses routes, lire le code qui les déclare et ajouter une route.
hecate: "0.x"
lua: "5.5"
order: 1
source_revision: 5592e1963bfcdc1a23ef100fad0aaae3ffd5c02f
---

# Votre première API

Dans ce tutoriel, vous exécutez une petite API JSON, vous l’appelez, vous lisez le code qui la déclare et vous
ajoutez une route. Il est écrit pour hecate 0.x et Lua 5.5, et utilise `examples/hello` du dépôt.

## L’exécuter

Depuis la racine du dépôt, construisez la commande `hecate` et préparez les modules de l’exemple :

```sh
lua tools/run.lua build-cli
lua tools/run.lua link-modules examples/hello
```

Puis, depuis `examples/hello` :

```sh
hecate test
HELLO_PORT=8080 hecate serve
```

Le serveur journalise l’adresse sur laquelle il écoute. Laissez-le tourner et ouvrez un second terminal.

## L’appeler

```sh
curl -s localhost:8080/hello/Ada
curl -s -X POST localhost:8080/greetings -H 'Content-Type: application/json' -d '{"name":"Ada","language":"fr"}'
curl -s -X POST localhost:8080/greetings -H 'Content-Type: application/json' -d '{"name":""}'
```

Le premier appel répond `{"message":"Hello, Ada!"}`. Le deuxième répond `201` avec une salutation en français. Le
troisième répond `422` avec des [détails de problème](../how-to/map-domain-errors-to-problem-details.md) : le nom est
vide, donc le schéma le refuse avant que votre code ne s’exécute.

## La lire

Toute l’application tient dans un fichier. Chaque route est déclarée une seule fois, avec ses schémas ; la
validation, la réponse à une requête refusée et le contrat en découlent.

<!-- example: examples/hello/src/hello/init.lua -->
```lua
-- examples/hello: a small JSON API, run through `hecate.Application`.
global <const> require, pairs, assert

local core = require("hecate.core")
local schema = require("hecate.schema")
local hecate = require("hecate")

local hello = {}

local Greeting = schema.object({ message = schema.string() })
local NewGreeting = schema.object({
  name = schema.string({ min_length = 1, max_length = 40 }),
  language = schema.default(schema.string({ min_length = 2, max_length = 2 }), "en"),
})
local Created = schema.object({ id = schema.integer(), message = schema.string() })

local GREETINGS <const> = { en = "Hello", fr = "Bonjour", es = "Hola" }

--- The controller of the greetings: the declaration style with a class.
---@class hello.GreetingController: hecate.kernel.Controller
local GreetingController = core.class("GreetingController", hecate.Controller)

hecate.Controller.route(GreetingController, {
  method = "GET", path = "/hello/{name}", name = "greeting.show", action = "show", summary = "Greets a name",
  parameters = { path = { name = schema.string({ min_length = 1, max_length = 40 }) } },
  responses = { [200] = Greeting, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(GreetingController, {
  method = "POST", path = "/greetings", name = "greeting.create", action = "create", summary = "Records a greeting",
  content = { ["application/json"] = NewGreeting },
  responses = { [201] = Created, [422] = hecate.problem.UnprocessableContent },
})

local next_id = 0

-- The dispatcher validates the path parameters and the content before the
-- action runs; the `assert` calls only tell the type checker that these
-- optional fields of `Request` are set here.

---@param request hecate.http.Request
function GreetingController:show(request)
  return { message = ("Hello, %s!"):format(assert(request.parameters.path).name) }
end

---@param request hecate.http.Request
function GreetingController:create(request)
  local content = assert(request.content)
  next_id = next_id + 1
  local word = GREETINGS[content.language] or GREETINGS.en
  return hecate.respond(201, { id = next_id, message = ("%s, %s!"):format(word, content.name) })
end

core.finalise(GreetingController)

--- The route module of the health check: the lightweight declaration style.
---@return hecate.kernel.RouteModule
function hello.health_routes()
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string() }) },
    action = function() return { status = "ok" } end,
  })
  return health
end

--- Builds the application. `options` are those of `hecate.Application`
--- (for example `server`, `logger`, `signals`).
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function hello.application(options)
  local merged = { routes = { hello.health_routes(), GreetingController } }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return hello
```

Trois points à noter :

- La route `GET /hello/{name}` déclare un paramètre de chemin et un schéma de réponse. L’action lit
  `request.parameters.path.name` comme une valeur déjà valide.
- La route `POST /greetings` déclare le contenu qu’elle accepte. `schema.default` renseigne `language` quand il
  manque.
- `/health` utilise un module de routes, le style léger. Contrôleurs et modules de routes se combinent librement ;
  voir [Construire une application avec des modules de fonctionnalité](../how-to/build-an-application.md).

## La modifier

Ajoutez une route à `health_routes`, par exemple `GET /health/version` qui répond `{ version = "0.1" }`, avec le
schéma de réponse `schema.object({ version = schema.string() })`. Redémarrez le serveur et appelez-la. Vérifiez
ensuite le contrat :

```sh
hecate contract export --output=openapi.json
```

La nouvelle route apparaît dans `openapi.json` avec son schéma de réponse, sans étape supplémentaire.

## Pour aller plus loin

- [Créer et exécuter un projet](../how-to/create-and-run-a-project.md) : le même parcours pour votre projet.
- [Router les requêtes](../how-to/route-requests.md) et [Configurer une application](../how-to/configure-an-application.md).
