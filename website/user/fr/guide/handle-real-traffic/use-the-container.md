---
description: Laisser hecate.container construire et câbler les services de la bibliothèque - le client de recherche, son client HTTP, un audit par requête - choisir la durée de vie de chaque instance, faire découvrir les erreurs au démarrage plutôt qu’en production, fermer les services dans l’ordre, et remplacer l’un d’eux par un fake dans un test.
order: 8
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Utiliser le conteneur

*Mes services ont besoin les uns des autres : le service de recherche a besoin d’un client HTTP, une requête a besoin d’un audit. Qui les construit, combien de temps chacun vit-il, et que se passe-t-il si je les câble mal ?*

La page précédente a écrit `Enrichment`, qui a besoin d’un client, d’une URL et d’un délai. Quelqu’un doit créer le client une fois, le donner à `Enrichment`, et fermer son pool quand l’application s’arrête. Dans un petit programme, vous le faites à la main dans `main.lua`. Quand l’application grandit, l’ordre de création, la durée de vie de chaque objet et le nettoyage deviennent un casse-tête que vous résolvez de nouveau à chaque ajout d’un service. Un **conteneur** le résout une fois pour toutes. Le code est le projet
`examples/bookshelf-traffic`.

## L’idée : dire ce dont on a besoin, ne pas le construire

Quand un objet a besoin d’un autre, il peut le construire lui-même, le chercher à un endroit global, ou le **recevoir** de celui qui le crée. La troisième voie s’appelle l’injection de dépendances, et c’est celle qu’utilise hecate : un service liste ce dont il a besoin dans son constructeur et ne demande jamais rien d’autre. Il n’y a pas de conteneur global, et aucun moyen pour un service d’en atteindre un.

Le [conteneur](../../reference/glossary.md#object-model-and-architecture) (*container*) est l’objet qui fait la création. Vous lui dites, en un seul endroit, quels [services](../../reference/glossary.md#object-model-and-architecture) (*services*) existent, ce dont chacun a besoin et combien de temps une instance doit vivre. Cet endroit est la
[racine de composition](../../reference/glossary.md#object-model-and-architecture) (*composition root*). Le conteneur vérifie ensuite tout le graphe avant que rien ne s’exécute, et construit chaque service la première fois qu’on le lui demande.

```mermaid
flowchart TD
    E["enrichment"] --> H["http_client"]
    E --> L["lookup_settings"]
    A["audit"] --> K["clock"]
    A --> T["audit_trail"]
    R["route des détails"] --> E
    R --> A
```

`hecate.container` ne dépend que de `hecate.core`, n’a besoin d’aucun module natif, et ne suspend jamais. Le noyau l’utilise : vous passez une fonction `services` à l’`Application`, et le noyau lie, valide, ouvre une portée par requête et ferme tout à la fin.

## Lier les services

Un conteneur s’utilise en trois temps : **lier** les services, **valider** le graphe une fois, puis **résoudre** des services. Voici la racine de composition de la bibliothèque.

<!-- example: examples/bookshelf-traffic/src/bookshelf/services.lua -->
```lua
-- The composition root of the services: what each one needs, and how long
-- one instance lives. The container checks the whole graph at boot.
local core = require("hecate.core")
local http = require("hecate.http")
local container = require("hecate.container")
local Enrichment = require("bookshelf.enrichment")

local services = {}

--- The clock of the application: the one place that knows what time it is.
---@class traffic.Clock
---@overload fun(): traffic.Clock
local Clock = core.class("Clock")
function Clock:now() return os.time() end
services.Clock = core.finalise(Clock)

--- What one request did, written down while it runs and kept when it ends.
---@class traffic.Audit
---@field notes string[]
---@field clock traffic.Clock
---@field trail table[]
---@overload fun(clock: traffic.Clock, trail: table[]): traffic.Audit
local Audit = core.class("Audit")

---@param clock traffic.Clock
---@param trail table[]  shared by every request: where finished audits go
function Audit:init(clock, trail)
  self.clock, self.trail, self.notes = clock, trail, {}
end

--- Writes down one thing the request did.
---@param text string
function Audit:note(text) self.notes[#self.notes + 1] = text end

--- Called by the container when the request ends: the audit joins the trail.
function Audit:__close()
  self.trail[#self.trail + 1] = { at = self.clock:now(), notes = self.notes }
end
services.Audit = core.finalise(Audit)

--- What the services are built from.
---@class traffic.ServiceOptions
---@field shelf traffic.Store  the catalogue
---@field lookup_url string  where the lookup service is
---@field lookup_timeout number  seconds one lookup may take

--- Binds the services of the bookshelf.
---@param binder hecate.container.Container
---@param options traffic.ServiceOptions
function services.bind(binder, options)
  binder:bind("clock", Clock, { lifetime = container.Lifetime.singleton })
  binder:bind("shelf", function() return options.shelf end, { lifetime = "singleton" })
  binder:bind("audit_trail", function() return {} end, { lifetime = "singleton" })
  binder:bind("lookup_settings", function()
    return { url = options.lookup_url, timeout = options.lookup_timeout }
  end, { lifetime = "singleton" })
  binder:bind("http_client", function() return http.Client({ request_timeout = 10 }) end,
    { lifetime = "singleton" })
  binder:bind("enrichment", Enrichment, {
    lifetime = "singleton",
    requires = { "http_client", "lookup_settings" },
  })
  binder:bind("audit", Audit, { lifetime = "scoped", requires = { "clock", "audit_trail" } })
end

return services
```

`bind(key, definition, options?)` enregistre un service, et renvoie le conteneur pour que les appels s’enchaînent.

- La **clé** est une chaîne non vide, ou une [interface](../../reference/glossary.md#object-model-and-architecture) fabriquée par
  `core.interface`. Une clé a une seule liaison : la lier deux fois lève `DuplicateBindingError`. `has(key)` dit si une clé
  est liée, sans rien construire.
- La **définition** est une classe finalisée, appelée comme `Class(dependency1, dependency2, ...)`, ou une fonction (une fabrique),
  appelée avec les mêmes arguments. `http_client` et les réglages sont des fabriques.
- `requires` liste les clés des dépendances, dans l’ordre des arguments du constructeur. Les dépendances sont déclarées,
  jamais devinées d’après les noms de paramètres. `enrichment` exige `http_client` et `lookup_settings`, et les reçoit sous la forme
  `Enrichment(client, settings)`.
- `lifetime` est obligatoire : `"singleton"`, `"scoped"` ou `"transient"` (ou un membre de `container.Lifetime`). Lier sans
  lève `ArgumentError`, de sorte que ce qu’un service partage est toujours écrit là où il est lié.

Une définition doit s’exécuter jusqu’au bout sans suspendre. Tant que l’une suspend, résoudre la même clé depuis un autre
calcul lève `ContainerError`.

## Choisir une durée de vie

Combien de temps une instance doit-elle vivre ? C’est une question de partage, et la réponse diffère selon le service.

- **`singleton`** : une instance pour tout le conteneur. Elle est créée à la première résolution, puis partagée. Le client HTTP
  en est un : son pool est tout l’intérêt. Tout comme l’horloge, et l’étagère.
- **`scoped`** : une instance par [portée de service](../../reference/glossary.md#object-model-and-architecture) (*service scope*), créée à
  la première résolution dans cette portée et partagée à l’intérieur. `audit` est `scoped` : tout ce que fait une requête s’écrit dans
  le même audit, et la requête suivante en commence un nouveau.
- **`transient`** : une nouvelle instance à chaque résolution, jamais mise en cache. Elle est fermée par sa portée si elle définit `__close`.

Une portée de service est la région dans laquelle un service `scoped` a une seule instance. `container:open_scope()` en crée une, et le
noyau en ouvre une pour chaque requête, sous le nom `request.services`, et la ferme quand la requête se termine. Ce n’est pas une portée du réacteur :
c’est une valeur ordinaire, et tout calcul qui la reçoit voit les mêmes instances `scoped`. Un service `scoped` est
partagé entre les `fork`, pas copié.

```mermaid
flowchart TD
    C["conteneur<br/>singletons : clock, http_client, enrichment"] --> Q1["requête 1<br/>portée : son propre audit"]
    C --> Q2["requête 2<br/>portée : son propre audit"]
```

La route des détails résout ce dont elle a besoin depuis la portée de sa requête.

<!-- example: examples/bookshelf-traffic/src/bookshelf/details.lua -->
```lua
-- The route module of `GET /books/{id}/details`: a book with what another
-- service knows about its ISBN. Its services come from the container of the
-- request.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local details = {}

--- The route module of the details.
---@return hecate.kernel.RouteModule
function details.routes()
  local routes = hecate.routes("details")

  routes:get("/books/{id}/details", {
    name = "books.details",
    summary = "Shows a book with the details another service knows",
    parameters = { path = { id = schemas.BookId } },
    responses = {
      [200] = schemas.BookDetails,
      [404] = hecate.problem.NotFound,
      [502] = hecate.problem.BadGateway,
      [504] = hecate.problem.GatewayTimeout,
    },
    action = function(request)
      local id = assert(request.parameters.path).id
      local shelf = request.services:resolve("shelf")
      local book = shelf.books[id]
      if book == nil then return catalogue.find_book(shelf, id) end
      request.services:resolve("audit"):note(("details of book %d"):format(id))
      local found, reason = request.services:resolve("enrichment"):lookup(book.isbn)
      if found == nil and reason == "timeout" then
        return hecate.problem.GatewayTimeout({ detail = "The lookup service is too slow." })
      elseif found == nil and reason ~= "unknown" then
        return hecate.problem.BadGateway({ detail = "The lookup service failed: " .. reason .. "." })
      end
      found = found or {}
      return {
        book = book,
        pages = found.pages,
        publisher = found.publisher,
        subjects = found.subjects or {},
      }
    end,
  })

  return routes
end

return details
```

Remarquez que la route ne construit jamais rien. `request.services:resolve("enrichment")` renvoie l’instance partagée, et
`resolve("audit")` celle de cette requête. Seuls la racine de composition et le noyau appellent `resolve`. Un contrôleur peut demander
ses services sans même cela : une table `dependencies` associe un nom de champ à un nom de liaison, et le noyau remplit les
champs d’une nouvelle instance de contrôleur pour chaque requête.

Règles de résolution : `scope:resolve(key)` construit n’importe quel service. `container:resolve(key)` construit les singletons, et les `transient` dont
toutes les dépendances sont des singletons ou des `transient`, car il n’a pas de portée de service. Un service qui a besoin d’un service `scoped`, ou un
`transient` fermable qu’aucun singleton ne possède, lève `LifetimeError` à cet endroit, avant que quoi que ce soit ne soit construit.

## Voir les durées de vie, un fake et une erreur

Le script `tour/container.lua` démarre la bibliothèque avec deux fakes à la place de vrais services, puis vérifie les durées de vie et
fait échouer une composition. Lancez-le avec `hecate run tour/container.lua`.

<!-- example: examples/bookshelf-traffic/tour/container.lua -->
```lua
-- The services of the bookshelf: lifetimes, injection, a fake in a test, and
-- the mistakes the container finds at boot. Run it from the project
-- directory: `hecate run tour/container.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local container = require("hecate.container")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- Two fakes: a clock that always says the same time, and a lookup service
-- that knows one book. They stand in for the real services in a test.
local fixed_clock = { now = function() return 1700000000 end }
local fake_enrichment = {
  lookup = function(_, isbn)
    if isbn == "9780441172719" then return { pages = 412, subjects = { "ecology" } } end
    return nil, "unknown"
  end,
}

reactor.run(function()
  local client, application = test.boot(bookshelf.options(), {
    { key = "clock", value = fixed_clock },
    { key = "enrichment", value = fake_enrichment },
  })
  local services = assert(application.container)
  local bearer = { Authorization = "Bearer s3cret" }
  client:post("/authors", { json = { name = "Frank Herbert" }, fields = bearer })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
    fields = bearer,
  })

  -- A singleton is one object for the whole application.
  print(services:resolve("enrichment") == services:resolve("enrichment"))
  -- Prints: true

  -- The action of `GET /books/{id}/details` resolves what it needs from the
  -- scope of its request, here with the fakes.
  local details = client:get("/books/1/details")
  print(details.status, pretty(details:read_json()))
  -- Prints: 200	{
  --   "book": {
  --     "author_id": 1,
  --     "id": 1,
  --     "isbn": "9780441172719",
  --     "title": "Dune"
  --   },
  --   "pages": 412,
  --   "subjects": [
  --     "ecology"
  --   ]
  -- }

  -- A request that never asks for the audit creates none: it is built on
  -- first use.
  client:get("/books/9/details")

  -- The request left one audit when its scope closed, at the time of the
  -- fake clock.
  for _, audit in ipairs(services:resolve("audit_trail")) do
    print(audit.at, json.encode(audit.notes))
    -- Prints: 1700000000	["details of book 1"]
  end

  -- A scoped service is one object per service scope. The kernel opens one
  -- scope for each request and closes it when the request ends.
  do
    local request <close> = services:open_scope()
    local other <close> = services:open_scope()
    print(request:resolve("audit") == request:resolve("audit"))
    -- Prints: true
    print(request:resolve("audit") == other:resolve("audit"))
    -- Prints: false
  end
end)

-- The container finds the mistakes of a composition at boot, all at once.
local broken = container.Container()
local function service() return {} end
broken:bind("exporter", service, { lifetime = "singleton", requires = { "report" } })
broken:bind("report", service, { lifetime = "singleton", requires = { "exporter" } })
broken:bind("cache", service, { lifetime = "singleton", requires = { "audit" } })
broken:bind("audit", service, { lifetime = "scoped" })
broken:bind("mailer", service, { lifetime = "singleton", requires = { "smtp" } })
local ok, graph = pcall(function() broken:validate() end)
---@cast graph hecate.container.GraphError
print(ok, #graph.context.problems)
-- Prints: false	3
for _, problem in ipairs(graph.context.problems) do
  print(problem.code, problem.context.path and table.concat(problem.context.path, " -> "))
  -- Prints: hecate.container.CycleError	exporter -> report -> exporter
  -- hecate.container.LifetimeError	cache -> audit
  -- hecate.container.MissingBindingError	mailer -> smtp
end
```

**Remplacements.** `test.boot(options, overrides)` prend une liste de remplacements. Le script remplace l’horloge par un objet
qui dit toujours la même heure, et `enrichment` par un objet qui connaît un livre. Aucun réseau n’est en jeu : la requête
`GET /books/1/details` a renvoyé le livre avec les pages et les sujets du fake. La route n’a pas été modifiée, et ne
le savait pas. C’est la récompense de l’injection par constructeur.

**Singleton.** Le premier affichage est `true` : deux résolutions de `enrichment` donnent le même objet.

**`scoped`, paresseusement.** La deuxième requête, pour un livre qui n’existe pas, n’a jamais demandé l’audit, donc aucun n’a été construit. L’
audit de la première requête a été écrit quand sa portée s’est fermée : un enregistrement, à l’heure de l’horloge fake, avec la
note que la route a ajoutée. Puis, avec des portées ouvertes à la main, le même audit dans une portée (`true`) et un autre dans une
autre portée (`false`).

**Erreurs au démarrage.** Les dernières lignes composent un graphe de travers de trois façons, et `validate` signale chaque problème d’un coup, dans
l’ordre des liaisons, pas seulement le premier : un cycle (`exporter` a besoin de `report`, qui a besoin de `exporter`), un singleton `cache`
qui dépend du `scoped` `audit` (il garderait en vie pendant tout le processus un objet d’une seule requête), et une liaison
manquante (`mailer` a besoin de `smtp`, que personne n’a lié). Le chemin est affiché pour que vous puissiez trouver le fil à couper.

Pourquoi valider au démarrage ? Un graphe faux est une erreur du *code*, pas des données. Le trouver au démarrage de l’application est
un déploiement raté que personne ne voit. Le trouver à la première requête qui a besoin du service est un incident.

## Valider au démarrage

`container:validate()` vérifie chaque liaison sans rien construire. Il signale :

- une **liaison manquante** : une clé requise qui n’est pas liée (`MissingBindingError`) ;
- un **cycle** : `a -> b -> c -> a`, le cas le plus court étant une liaison qui s’exige elle-même (`CycleError`) ;
- une **violation de durée de vie** : un singleton qui dépend d’un service `scoped`, directement ou par des `transient`
  (`LifetimeError`) ;
- une classe qui n’implémente pas la clé d’**interface** (`core.ConformanceError`).

Il n’y a pas de résolution paresseuse pour casser un cycle : restructurez plutôt les services, par exemple en donnant à la partie partagée son
propre service dont les deux ont besoin.

`validate` rassemble tous les problèmes et lève une seule `GraphError` ; `err.context.problems` les liste. Un graphe validé n’en lève
aucun au moment d’une requête : ce qui peut encore échouer, c’est le code d’un constructeur. La validation gèle aussi le conteneur :
ensuite, `bind` et `override` lèvent `core.StateError`, et avant qu’elle ait réussi, `resolve` et `open_scope` aussi.

`validate` renvoie le conteneur et une liste d’**avertissements**, qui ne le font jamais échouer. Un singleton qui dépend directement d’un
`transient` reçoit un avertissement avec `code = "singleton_over_transient"`, car ce `transient` est construit une fois et vit aussi longtemps
que le processus. Le conteneur n’a pas de journaliseur ; le noyau rapporte les avertissements.

Voici un petit exemple des trois durées de vie, avec un `transient` :

<!-- example: packages/container/examples/hecate.container.Container.lua -->
```lua
-- Bind services, validate the graph at boot, then resolve them: a singleton
-- is shared, a scoped service lives in one service scope (one per request), a
-- transient is built for each caller.
local core = require("hecate.core")
local container = require("hecate.container")

local Clock = core.class("Clock")
function Clock:now() return 1700000000 end
core.finalise(Clock)

local Session = core.class("Session")
function Session:init(clock) self.opened_at = clock:now() end
function Session:__close() self.closed = true end
core.finalise(Session)

local c = container.Container()
c:bind("clock", Clock, { lifetime = "singleton" })
c:bind("session", Session, { lifetime = "scoped", requires = { "clock" } })
c:validate()

local session
do
  local request <close> = c:open_scope()
  session = request:resolve("session")
  print(session == request:resolve("session"))
  -- Prints: true
  print(c:open_scope():resolve("session") == session)
  -- Prints: false
  print(c:resolve("clock") == request:resolve("clock"))
  -- Prints: true
end
-- Closing the scope closes its scoped services.
print(session.closed)
-- Prints: true

-- A mistake in the composition is found at boot, with every problem at once.
local broken = container.Container()
broken:bind("a", function() end, { lifetime = "transient", requires = { "b" } })
broken:bind("b", function() end, { lifetime = "transient", requires = { "a", "missing" } })
local ok, err = pcall(function() broken:validate() end)
---@cast err hecate.container.GraphError
print(ok, err.context.problems[1].context.path[1], #err.context.problems)
-- Prints: false	a	2
```

## Fermer les services dans l’ordre

Un service dont l’instance définit `__close` est fermé par son propriétaire, dans l’ordre inverse de la création. L’audit ferme sa
portée (c’est ainsi qu’il a rejoint la trace) ; le client HTTP ferme son pool quand le conteneur se ferme, ce que fait `Application:serve`
à son retour.

- Un service `scoped`, et un `transient` fermable, sont fermés quand la portée de service qui les a résolus se ferme.
- Un singleton, et un `transient` fermable qu’il a reçu, sont fermés quand le conteneur se ferme.
- Un `transient` sans `__close` n’est jamais suivi.

Chaque fermeture est tentée. La première erreur est levée ensuite, et les autres sont dans `context.suppressed`. La fermeture est
idempotente, et une portée ou un conteneur fermé refuse `resolve`.

Une portée qui possède un `transient` le ferme, donc ne mettez pas de `<close>` dessus vous-même. Pour le fermer plus tôt, appelez
`scope:release(instance)` : il ferme l’instance une fois et cesse de la suivre. Libérer une instance que la portée ne suit pas
lève `ContainerError`, et la libérer deux fois aussi. Une portée de longue durée garde les `transient` fermables qu’elle a résolus
jusqu’à sa fermeture ou jusqu’à ce que vous les libériez. Une instance renvoyée plusieurs fois par une fabrique est fermée une fois, et l’instance d’un
singleton, renvoyée de nouveau par une fabrique `transient`, reste au conteneur.

## Erreurs de construction

Une erreur levée par un constructeur ou une fabrique devient une `ConstructionError` : sa `cause` est l’erreur d’origine,
`context.key` dit quel service a échoué et `context.path` par quelle chaîne on l’a atteint. `CancellationError` et
`DeadlineExceededError` passent sans changement. Un constructeur qui renvoie `nil` lève aussi `ConstructionError`, tout comme
un produit de fabrique qui n’implémente pas sa clé d’interface (`core.ConformanceError`, après avoir été fermé s’il définit
`__close`). Une construction échouée ne met rien en cache : la résolution suivante réessaie.

## Remplacer un service dans un test

`override(key, definition, options?)` remplace une liaison avant `validate`. Sans `options`, il garde la durée de vie et les
`requires` de la liaison remplacée ; avec `options`, `lifetime` est obligatoire. Une clé qui n’est pas liée lève
`MissingBindingError`, si bien qu’une clé mal orthographiée ne peut pas créer un service par accident.

`override_with_instance(key, value)` lie un objet existant comme singleton sans dépendances : la façon habituelle d’injecter
un [fake](../../reference/glossary.md#testing) (*fake*). La clé doit être liée. Pour une clé d’interface, la valeur doit l’implémenter, sinon
`core.ConformanceError` est levée à l’appel. Le conteneur ne ferme jamais cet objet, même s’il définit `__close` :
vous l’avez construit, c’est à vous de le fermer. Le nouveau graphe est validé dans son ensemble, si bien qu’un remplacement ne peut pas ajouter un cycle ou une
dépendance captive sans qu’on le remarque.

`test.boot` le fait pour vous, comme l’a montré le script : ses remplacements sont appliqués après que chaque module a lié ses propres
services, si bien qu’un fake prend la place du vrai quel que soit celui qui l’a lié.

## Les erreurs

Toutes les erreurs du conteneur étendent `core.ConfigurationError` : `ContainerError`, `DuplicateBindingError`, `MissingBindingError`,
`CycleError`, `LifetimeError`, `GraphError` et `ConstructionError`. Un mauvais argument lève `core.ArgumentError`. Un usage dans
le mauvais état lève `core.StateError` : un usage avant `validate`, `bind` ou `override` après, et tout usage après `close`.
Dans les messages et `context`, une interface est désignée par son nom.

## Aller plus loin

- [Documenter votre projet](document-your-project.md) : la dernière page de cette partie. La bibliothèque est construite ; comment écrire
  sa documentation et la publier avec `hecate doc` ?
- [Construire une application avec des modules fonctionnels](../make-it-serious/build-an-application.md) : la fonction `services` d’un
  module fonctionnel, et comment les modules ordonnent leurs services.
- [Tester une application](../start/test-an-application.md) : démarrer avec des remplacements et appeler l’API sans socket.
- [Utiliser le client HTTP](use-the-http-client.md) : le service que le conteneur câble ici.
- [Concurrence](../concurrency-and-processes/concurrency.md) : les services `scoped` comme moyen d’éviter l’état partagé.
- Référence : [`hecate.container`](../../reference/container/index.md).
