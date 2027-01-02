---
description: Protéger les routes d’écriture de la bibliothèque avec un filtre d’authentification et laisser un navigateur l’appeler depuis un autre site avec un filtre CORS - ce qu’est un filtre, les quatre couches et leur ordre, ce que voit chaque couche, et ce qui n’existe pas encore.
order: 3
source_hash: 75ec1ec49878302e
---

# Filtres

*Comment exécuter du code autour de mes actions, pour vérifier qui appelle ou pour laisser un navigateur appeler depuis un autre site, sans le répéter dans chaque action ?*

La bibliothèque accepte désormais des livres de n’importe qui. Deux besoins apparaissent à la fois. Seuls les utilisateurs connus doivent pouvoir ajouter ou modifier des données, et une page web servie depuis `https://shelf.example` doit avoir le droit d’appeler l’API. Les deux concernent *la requête*, pas les livres. Écrire la vérification dans chaque action la répéterait, et l’oublier une seule fois serait une faille. Un
[filtre](../../reference/glossary.md#object-model-and-architecture) (*filter*) est l’endroit de ce genre de code : il enveloppe l’
[action](../../reference/glossary.md#object-model-and-architecture) d’une route. Le code est le projet
`examples/bookshelf-traffic`.

## Une chaîne autour de l’action

Les filtres d’une requête forment une
[chaîne de responsabilité](../../reference/glossary.md#object-model-and-architecture) (*chain of responsibility*) : une liste ordonnée de gestionnaires,
dont chacun voit la requête à l’aller et le résultat au retour, et peut arrêter la requête avant le suivant.

```mermaid
flowchart TD
    Q["requête"] --> F1["filtre 1<br/>authentifier"]
    F1 -->|"laisse passer"| F2["filtre 2<br/>un autre"]
    F2 -->|"laisse passer"| A["action"]
    F1 -->|"refuse : 401"| R["réponse"]
    A --> F2
    F2 --> F1
    F1 --> R
```

Un filtre qui refuse répond de lui-même, et l’action ne s’exécute jamais. Un filtre qui transmet la requête récupère le résultat et peut le modifier. Pensez aux couches d’un oignon : la requête entre en les traversant toutes, la réponse en sort en les traversant toutes en sens inverse.

## Écrire un filtre

Un filtre est toute table dotée d’une fonction `handle(self, request, next)` : une table simple ou une instance de classe.

```lua
local pass_through = {
  handle = function(self, request, next)
    local result = next(request)  -- the rest of the chain, then the action
    return result
  end,
}
```

Dans `handle`, un filtre peut faire trois choses.

- **Transmettre** la requête avec `return next(request)`, éventuellement après l’avoir modifiée.
- **Court-circuiter** : renvoyer un résultat sans appeler `next`, de sorte que l’action ne s’exécute jamais.
- **Post-traiter** : modifier ce que `next` a renvoyé avant de le renvoyer.

Une erreur levée par un filtre est traitée comme une erreur de l’action : elle devient des
[détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md). La chaîne est composée une fois, au démarrage, si bien qu’un filtre ne coûte aucune allocation par requête. Rien n’empêche un filtre d’appeler `next` deux fois ; ne le faites qu’à dessein.

## Authentifier avec un filtre

L’authentification répond à *qui appelle ?* La bibliothèque utilise un jeton porteur (*bearer token*) : le client écrit
`Authorization: Bearer <token>`, et le filtre cherche le jeton. Une requête sans jeton connu est refusée avec
`401 Unauthorized`, et la RFC 9110 demande que la réponse dise comment s’authentifier, dans un champ `WWW-Authenticate`. Voici les
deux filtres du projet.

<!-- example: examples/bookshelf-traffic/src/bookshelf/filters.lua -->
```lua
-- Two filters of the bookshelf: authentication, which refuses a request
-- before its action runs, and CORS, which answers the preflight request of
-- a browser and marks the responses to an allowed origin.
local schema = require("hecate.schema")
local hecate = require("hecate")
local http = require("hecate.http")

local filters = {}

---@class traffic.Request : hecate.kernel.Request
---@field principal string?  the user the authentication filter recognised

--- The filter that lets through the requests with a known bearer token and
--- sets `request.principal`; it answers any other with a 401 and the
--- `WWW-Authenticate` field that RFC 9110 asks for.
---@param tokens table<string, string>  bearer token to user name
---@return hecate.kernel.Filter
function filters.authenticate(tokens)
  return {
    handle = function(_, request, next)
      local token = (request.fields:get("Authorization") or ""):match("^Bearer (%S+)$")
      local user = token and tokens[token]
      if user == nil then
        local refused = http.problem.response(401, "A bearer token is needed.")
        refused.fields:set("WWW-Authenticate", 'Bearer realm="bookshelf"')
        return refused
      end
      request.principal = user
      return next(request)
    end,
  }
end

--- The filter that answers CORS for one origin. It is global, because the
--- preflight `OPTIONS` request of a browser matches no declared route and
--- only the global filters see it.
---@param allowed_origin string  `https://shelf.example`
---@return hecate.kernel.Filter
function filters.cors(allowed_origin)
  return {
    handle = function(_, request, next)
      local origin = request.fields:get("Origin")
      if origin ~= allowed_origin then return next(request) end
      local response
      if request.method == "OPTIONS" and request.fields:get("Access-Control-Request-Method") then
        response = http.Response(204)
        response.fields:set("Access-Control-Allow-Methods", "GET, POST, PUT")
        response.fields:set("Access-Control-Allow-Headers", "Authorization, Content-Type")
        response.fields:set("Access-Control-Max-Age", "600")
      else
        -- A global filter receives a Response: the result is serialised.
        response = next(request)
      end
      response.fields:set("Access-Control-Allow-Origin", origin)
      response.fields:add("Vary", "Origin")
      return response
    end,
  }
end

--- The route module of `GET /me`: who the authentication filter saw.
---@param protect hecate.kernel.Filter
---@return hecate.kernel.RouteModule
function filters.me_routes(protect)
  local routes = hecate.routes("me", { filters = { protect } })
  routes:get("/me", {
    name = "me.show",
    summary = "Shows the authenticated user",
    responses = {
      [200] = schema.object({ user = schema.string() }),
      [401] = hecate.problem.Unauthorized,
    },
    ---@param request traffic.Request
    action = function(request) return { user = request.principal } end,
  })
  return routes
end

return filters
```

Le filtre d’authentification est une fonction qui renvoie un filtre, de sorte que la table des jetons est donnée une fois, au démarrage. Il court-circuite avec un `401`, ou il range l’utilisateur sur la requête (`request.principal`, un champ simple de votre cru, déclaré par la classe `traffic.Request` pour le vérificateur de types) et transmet. Les routes qui écrivent le listent : `filters = { protect }` dans la déclaration de la route, comme vous l’avez vu dans le module des auteurs de
[Acheminer les requêtes](route-requests.md). Les routes qui ne font que lire n’en déclarent aucun, donc `GET /authors` reste ouvert.

Le script `tour/filters.lua` montre ce que lit un client. Lancez-le avec `hecate run tour/filters.lua`.

<!-- example: examples/bookshelf-traffic/tour/filters.lua -->
```lua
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
```

Le premier affichage est le refus : `401` et le champ `WWW-Authenticate`. Remarquez que la deuxième requête, une lecture, passe sans jeton. Ensuite, un mauvais jeton reçoit les mêmes détails de problème que l’absence de jeton : la réponse ne dit pas lequel c’était. Un jeton connu atteint l’action, et `GET /me` montre que le filtre a dit à l’action qui il a vu : `ada`.

Une dernière chose, facile à manquer. Le filtre s’est exécuté *avant que le noyau ne lise le corps de la requête*. La validation des entrées a lieu après le dernier filtre, juste avant l’action : une requête refusée par un filtre ne coûte donc aucune lecture de son contenu.

> [!WARNING] La recherche dans la table est une illustration
> `tokens[token]` compare des textes d’une façon qui peut révéler, par le temps de réponse, combien de premiers caractères étaient justes. Dans une vraie
> application, utilisez l’[authentification porteuse de `hecate.security`](use-bearer-tokens.md) avec un vrai
> vérificateur, ou ne gardez que des empreintes de jetons et comparez en temps constant.

Pour refuser avec un corps seulement, sans champ à ajouter, un filtre peut aussi renvoyer un problème tel que
`hecate.problem.Forbidden { detail = "..." }` : la sérialisation après la chaîne y répond.

## Répondre à CORS avec un filtre {#answer-cors-with-a-filter}

Un navigateur exécute une page depuis une **origine** (schéma, hôte et port), et par défaut il interdit à cette page de lire la réponse d’un serveur d’une autre origine. C’est la *politique de même origine* (*same-origin policy*), et elle protège les utilisateurs. **CORS** (*cross-origin resource sharing*, partage de ressources entre origines) est la façon dont un serveur dit « cette autre origine a le droit ». La page de `https://shelf.example` appelle l’API à une autre adresse, donc l’API doit dire oui.

Pour une requête qui pourrait modifier des données (un `PUT`, ou un `POST` avec du JSON), le navigateur envoie d’abord une **requête de contrôle préalable** (*preflight*) : une requête `OPTIONS` qui demande la permission, avec les champs `Origin` et `Access-Control-Request-Method`. Ce n’est que si la réponse l’autorise que le navigateur envoie la vraie requête.

```mermaid
sequenceDiagram
    participant B as Navigateur
    participant A as API
    B->>A: OPTIONS /books (Origin, Request-Method POST)
    A-->>B: 204 Allow-Origin, Allow-Methods
    B->>A: POST /books (Origin, Authorization)
    A-->>B: 201 Allow-Origin
```

Le filtre CORS du projet est *global*, pour deux raisons, et la seconde moitié du script montre les deux. La requête de contrôle préalable ne correspond à aucune route déclarée (le routeur répond lui-même à `OPTIONS`), et seuls les filtres globaux la voient. Et un filtre global reçoit une `Response`, donc il peut poser `Access-Control-Allow-Origin` sur chaque réponse, y compris un `401` venu d’un filtre interne : sans cela, le navigateur cacherait le refus à la page. Il ajoute `Vary: Origin` pour qu’un cache garde une réponse par origine.

Dans les affichages : la requête de contrôle préalable est un `204` qui liste les méthodes autorisées et reprend l’origine. Le `POST` refusé porte tout de même `Access-Control-Allow-Origin`. Et une requête de `https://evil.example` n’obtient aucun champ de ce genre (`nil`) : le serveur a répondu, mais le navigateur ne donnera pas la réponse à cette page. Notez que CORS est une règle que font respecter les navigateurs ; elle n’arrête jamais un `curl`. Elle ne remplace pas l’authentification.

### Utiliser le filtre CORS fourni

Quand la politique est une liste d’origines, inutile d’écrire le filtre. `hecate.kernel` en fournit un, piloté par des clés, de sorte qu’un conteneur puisse le régler depuis son environnement. Il est désactivé tant que vous ne l’activez pas et n’autorise aucune origine par défaut.

```text
HECATE_CORS__ENABLED=true
HECATE_CORS__ALLOWED_ORIGINS=https://app.example.com,https://admin.example.com
HECATE_CORS__ALLOWED_HEADERS=Authorization,Content-Type
HECATE_CORS__ALLOW_CREDENTIALS=true
```

Les mêmes clés vont dans `config/default.lua` (sous `cors`) ou dans l’option `cors` de `Application`, qui l’emporte clé par clé.
Le filtre est le filtre global le plus externe. Il répond lui-même à une requête de contrôle préalable, avec `204`, et ajoute
`Access-Control-Allow-Origin` aux réponses d’une origine autorisée. Par défaut, seuls `GET`, `HEAD` et `POST` sont autorisés
et `max_age` vaut 600 : listez `allowed_methods` quand vous avez besoin de `PUT` ou de `DELETE`, sinon leur requête de contrôle préalable est refusée en silence.
Les origines sont comparées exactement, comme le navigateur les écrit (`scheme://host[:port]`, en minuscules). Une requête de contrôle préalable qui demande
une méthode ou un champ d’en-tête que vous n’avez pas autorisé n’obtient aucune permission, et le navigateur bloque donc l’appel. `*` est accepté seul,
et jamais avec des identifiants : le démarrage échoue avec une `ArgumentError` qui nomme la clé. La spécification de configuration
liste chaque clé et sa valeur par défaut sous « The CORS keys ».

## Quatre couches, et leur ordre

Un filtre peut être attaché à quatre endroits. L’ordre est global, module, contrôleur, puis route, le plus externe d’abord. Dans une liste, le premier filtre est le plus externe.

- **Global** : l’option `filters` de `Application`. Elle s’applique à toute requête, y compris celles qui ne correspondent à aucune route.
- **Module fonctionnel** : le champ `filters` de la table du module. Il s’applique aux routes de ce module.
- **Contrôleur** : le champ de classe `filters`. Il s’applique aux routes de ce contrôleur.
- **Route** : le champ `filters` de la déclaration. Il s’applique à cette route.

L’exemple suit un filtre de chaque couche. Remarquez l’ordre affiché à l’aller, et l’ordre inverse au retour.

<!-- example: packages/hecate/examples/hecate.Application.filters.lua -->
```lua
-- The order of the filter chain: the filters of the application, of the
-- feature module, of the controller, then of the route, outermost first.
-- Each filter sees the request on the way in and the result on the way out.
local core = require("hecate.core")
local http = require("hecate.http")
local hecate = require("hecate")

-- A filter is any table with a `handle(self, request, next)` function.
local trail = {}
local function trace(name)
  return {
    handle = function(_, request, next)
      trail[#trail + 1] = name
      local result = next(request)
      trail[#trail + 1] = "/" .. name
      return result
    end,
  }
end

local Reports = core.class("Reports", hecate.Controller)
Reports.prefix = "/reports"
Reports.filters = { trace("controller") }
hecate.Controller.route(Reports, {
  method = "GET", path = "/daily", name = "report.daily", action = "daily",
  filters = { trace("route") },
})
function Reports:daily()
  trail[#trail + 1] = "action"
  return { total = 42 }
end
core.finalise(Reports)

local app = hecate.Application({
  filters = { trace("global") },
  modules = {
    { name = "reporting", routes = { Reports }, filters = { trace("module") } },
  },
})
local serve = app:boot()

local function get(target)
  trail = {}
  local request = http.Request({
    method = "GET", target = target, fields = http.Fields(),
  })
  return serve(request).status
end

print(get("/reports/daily"))
-- Prints: 200
print(table.concat(trail, " ", 1, 5))
-- Prints: global module controller route action
print(table.concat(trail, " ", 6))
-- Prints: /route /controller /module /global

-- Only the global filters see a request that matches no route.
print(get("/nothing"))
-- Prints: 404
print(table.concat(trail, " "))
-- Prints: global /global
```

Un module de routes n’a pas de couche propre. L’option `filters` de `hecate.routes(name, { filters = ... })` donne les filtres *par défaut* de ses routes : une route qui déclare `filters` les remplace, et `filters = {}` les supprime. Les filtres d’un contrôleur, en revanche, s’exécutent toujours, avant ceux de la route.

## Ce que voit chaque couche

Les filtres globaux enveloppent l’étape de routage. Ils voient toute requête : les réponses de problème `404`, `405` et `400` et la réponse automatique à `OPTIONS` passent par eux. Quand ils s’exécutent, la route n’est pas encore connue : `request.parameters.path` est vide et `request.services` n’est pas défini.

Les autres couches s’exécutent après le routage. Là :

- `request.services` est la [portée de service](../../reference/glossary.md#object-model-and-architecture) (*service scope*) de la requête,
  quand l’application a un conteneur ([Utiliser le conteneur](use-the-container.md)) ;
- `request.parameters.path` contient les paramètres de chemin sous forme de chaînes brutes ;
- les entrées ne sont pas encore validées. Le noyau convertit et valide le chemin, la requête, les champs d’en-tête, les cookies et le contenu
  après le dernier filtre, juste avant l’action.

Ce que renvoie `next` diffère aussi. Pour un filtre **global**, `next` renvoie une `hecate.http.Response` : le résultat est déjà sérialisé, et une erreur est déjà une réponse de problème. Pour un filtre de **module, de contrôleur ou de route**, `next` renvoie ce qu’a renvoyé l’action : une valeur, une `Response` ou un problème. La sérialisation a lieu après la chaîne. Un filtre qui pose des champs d’en-tête de réponse est donc un filtre global, ou doit traiter chaque sorte de résultat.

Une réponse dont le contenu est une fonction (un flux) est écrite après le retour de la chaîne. Un filtre peut en poser les champs, pas en lire ni en modifier le contenu.

## Ce qui n’existe pas encore

- **Compression.** hecate n’a aucun codec de compression. Un filtre pourrait remplacer le contenu d’une réponse par un contenu compressé, mais le codec serait une dépendance tierce, qui demande d’abord une décision d’architecture.
- **Identifiants de requête.** Lier un identifiant de requête dans le [contexte ambiant](../../reference/glossary.md#concurrency) (*ambient context*), pour que chaque enregistrement de journal d’une requête le porte, est conçu (ADR 0025) et différé. Un filtre global peut lire ou créer un champ `X-Request-Id` et le poser sur la réponse, et `log.bind({ request_id = id }, next, request)` le lie pour les enregistrements écrits pendant que le reste de la chaîne s’exécute (voir
  [Journaliser des enregistrements structurés](../make-it-serious/log-structured-records.md)).
- **Filtres intégrés.** Aucun filtre de journal d’accès, de limitation de débit ou d’authentification n’est fourni avec le noyau. Le journal d’accès est
  la fonction `on_response` du serveur (voir `examples/hello`).

## Aller plus loin

- [Encoder et décoder du JSON](encode-and-decode-json.md) : la question suivante. À quoi ressemblent sur le fil les nombres, les nulls et les listes de la
  bibliothèque, et qu’est-ce qui peut mal tourner ?
- [Utiliser le conteneur](use-the-container.md) : comment un filtre ou une action obtient ses services depuis `request.services`.
- [Servir du HTTP](serve-http.md) : retour à la couche sous le noyau, juste sous un filtre global.
- [Associer les erreurs de domaine à des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) : le `401` ci-dessus est
  un problème de plus ; la page montre comment déclarer les vôtres.
- [Journaliser des enregistrements structurés](../make-it-serious/log-structured-records.md) : journaliser qui a appelé, avec des champs liés.
