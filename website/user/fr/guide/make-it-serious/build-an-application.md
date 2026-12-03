---
description: Organisez l’étagère qui grandit en modules fonctionnels - un pour le catalogue, un pour les statistiques, un pour la vérification de santé - avec des contrôleurs qui reçoivent leurs services du conteneur, une racine de composition qui liste les modules, et un démarrage qui vérifie tout l’assemblage avant la première requête.
order: 6
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Construire une application avec des modules fonctionnels

*Mon étagère a maintenant des livres, des auteurs, une vérification de santé et bientôt des statistiques. Où va chaque morceau de code, et comment les morceaux se trouvent-ils ?*

Jusqu’ici, l’étagère était quelques fichiers : des schémas, un domaine, deux modules de routes. Cela ne passe pas à
l’échelle. Les livres ont besoin du catalogue. Les statistiques aussi. Un réglage comme la longueur par défaut d’une
liste doit atteindre une route sans que chaque fichier lise la configuration. Cette page réorganise l’étagère des pages
précédentes en **modules fonctionnels** (*feature modules*), montre les deux manières de déclarer des routes, et montre
comment un objet obtient ce dont il a besoin. Le code est le projet `examples/bookshelf-structured`, qui prolonge
`examples/bookshelf-configured` de [Configurer une application](configure-an-application.md).

## 1. La forme d’une application qui grandit

L’idée est de regrouper par **fonctionnalité**, pas par sorte de fichier. Tout ce qui concerne le catalogue (ses
schémas, ses problèmes, son domaine, ses routes) est au même endroit. L’application est alors une courte liste de tels
endroits et le code qui les assemble.

```mermaid
flowchart TD
    A["Application<br/>la racine de composition"] --> H["module fonctionnel<br/>health"]
    A --> C["module fonctionnel<br/>catalogue"]
    A --> S["module fonctionnel<br/>statistics"]
    C --> CC["contrôleurs<br/>books, authors"]
    C --> CS["service<br/>Catalogue"]
    S --> SC["contrôleur<br/>statistics"]
    S --> SS["service<br/>Statistics"]
    SS -.->|"requires"| CS
    H --> HR["module de routes<br/>health"]
```

Quatre mots portent toute la page. Chacun est défini dans le
[glossaire](../../reference/glossary.md#object-model-and-architecture), et chacun est expliqué ici à mesure qu’il
apparaît.

- Une **[action](../../reference/glossary.md#object-model-and-architecture)** est la fonction qui sert une route.
- Un **[contrôleur ou un module de routes](../../reference/glossary.md#object-model-and-architecture)** déclare des
  routes. Ce sont deux styles pour la même chose.
- Un **[module fonctionnel](../../reference/glossary.md#object-model-and-architecture)** est le regroupement par le noyau
  des routes et des services d’une fonctionnalité. (Le mot « module » seul serait ambigu avec un module Lua, c’est
  pourquoi on dit toujours « module fonctionnel » ici.)
- Un **[service](../../reference/glossary.md#object-model-and-architecture)** est un objet que l’application construit
  une fois et remet à qui en a besoin. Le **conteneur** (*container*) le construit.

L’arborescence du projet suit le schéma :

```text
src/bookshelf/
  init.lua                  the composition root
  settings.lua              the configuration
  request_context.lua       a global filter
  health.lua                feature module: health
  catalogue/                feature module: catalogue
    init.lua                  the module itself
    service.lua               the Catalogue service (the domain)
    schemas.lua, problems.lua
    books_controller.lua, authors_controller.lua
  statistics/               feature module: statistics
    init.lua, service.lua, controller.lua, schemas.lua
```

## 2. Deux manières de déclarer des routes

Un **module de routes** est la manière légère. `hecate.routes(name)` fabrique une liste, et vous y ajoutez des routes
avec `get`, `post` et les autres verbes. L’action est une fonction ordinaire. C’est le bon choix pour une petite
fonctionnalité sans rien à injecter. La vérification de santé de l’étagère en est un, enveloppé dans un module
fonctionnel :

<!-- example: examples/bookshelf-structured/src/bookshelf/health.lua -->
```lua
-- The feature module of the health check: a route module, the lightweight
-- way to declare routes, with nothing to inject.
local schema = require("hecate.schema")
local hecate = require("hecate")

local health = {}

--- The feature module of the health check. It names the shelf.
---@param shelf_name string
---@return hecate.kernel.FeatureModule
function health.module(shelf_name)
  local routes = hecate.routes("health")
  routes:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    tags = { "operations" },
    responses = { [200] = schema.object({ status = schema.string(), shelf = schema.string() }) },
    action = function() return { status = "ok", shelf = shelf_name } end,
  })
  return { name = "health", routes = { routes } }
end

return health
```

Un **module fonctionnel** est une table ordinaire. Elle a un `name` (unique), et les listes qu’elle possède : ici
`routes`. La fonction prend le nom de l’étagère parce que l’action en a besoin, et une fermeture (*closure*) est la façon
la plus simple de le lui donner.

Un **contrôleur** est l’autre style : une classe qui étend `hecate.Controller`, dont les méthodes sont les actions. C’est
le bon choix pour une fonctionnalité qui a un état ou des dépendances, parce que le framework le construit pour vous et
lui remet ce qu’il a demandé. Voici le contrôleur des livres :

<!-- example: examples/bookshelf-structured/src/bookshelf/catalogue/books_controller.lua -->
```lua
-- The controller of the books: one method per action. The container gives
-- each request a new instance, with its dependencies already set.
local core = require("hecate.core")
local hecate = require("hecate")
local problems = require("bookshelf.catalogue.problems")
local schemas = require("bookshelf.catalogue.schemas")

---@class bookshelf.structured.BooksController : hecate.Controller
---@field catalogue bookshelf.structured.Catalogue  the service of the shelf
---@field shelf_settings { default_limit: integer }  the `shelf` settings
local BooksController = core.class("BooksController", hecate.Controller)

BooksController.prefix = "/books"
-- Field of the controller, name of a binding of the container.
BooksController.dependencies = { catalogue = "catalogue", shelf_settings = "shelf_settings" }

hecate.Controller.route(BooksController, {
  method = "GET", path = "/", name = "books.list", action = "list",
  summary = "Lists the books, filtered by author or year",
  tags = { "books" },
  parameters = { query = schemas.BookFilter },
  responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(BooksController, {
  method = "GET", path = "/{id}", name = "books.show", action = "show",
  summary = "Shows a book",
  tags = { "books" },
  parameters = { path = { id = schemas.BookId } },
  responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
})
hecate.Controller.route(BooksController, {
  method = "POST", path = "/", name = "books.create", action = "create",
  summary = "Adds a book",
  tags = { "books" },
  content = { ["application/json"] = schemas.NewBook },
  responses = {
    [201] = schemas.Book,
    [409] = problems.DuplicateIsbn,
    [422] = hecate.problem.UnprocessableContent,
  },
})

---@param request hecate.Request
function BooksController:list(request)
  local filter = assert(request.parameters.query)
  filter.limit = filter.limit or self.shelf_settings.default_limit
  return self.catalogue:list_books(filter)
end

---@param request hecate.Request
function BooksController:show(request)
  return self.catalogue:find_book(assert(request.parameters.path).id)
end

---@param request hecate.Request
function BooksController:create(request)
  return hecate.respond(201, self.catalogue:add_book(assert(request.content)))
end

core.finalise(BooksController)

return BooksController
```

Lisez-le en quatre parties.

- **La classe.** `core.class("BooksController", hecate.Controller)` déclare une classe qui dérive de la base du
  framework. `core.finalise`, à la fin, la ferme. C’est le modèle objet de hecate, le même dans tous les paquets.
- **Le préfixe.** `prefix = "/books"` est placé devant le chemin de chaque route de la classe. Le chemin `/` désigne le
  préfixe lui-même, donc `GET /` est `GET /books`, et `/{id}` est `/books/{id}`.
- **Les routes.** `hecate.Controller.route(Class, spec)` déclare une route, avec les mêmes champs qu’une route d’un
  module de routes (`name`, `summary`, `parameters`, `content`, `responses`) plus `method`, `path` et `action`, qui nomme
  une **méthode** de la classe. Les routes sont des données : l’application les lit au démarrage, ce qui lui permet de
  les vérifier et de fabriquer le contrat. Le nouveau champ `tags` regroupe les opérations dans le contrat.
- **Les actions.** Chaque méthode reçoit la requête et renvoie ce que renvoie la fonction d’un module de routes : une
  table (réponse `200`), `hecate.respond(201, value)` pour un autre statut, ou un problème. `request.parameters.query` et
  `request.content` sont déjà valides, comme avant.

La ligne la plus importante est `dependencies`. Elle dit : avant qu’une méthode s’exécute, mets dans le champ
`catalogue` le service lié sous le nom `"catalogue"`, et dans le champ `shelf_settings` celui lié sous
`"shelf_settings"`. Le contrôleur ne cherche jamais rien. Il reçoit. Une nouvelle instance est construite **pour chaque
requête**, si bien qu’un champ n’est jamais partagé entre deux requêtes à moins que le service ne le soit.

> [!NOTE] Pour en savoir plus : les déclarations de routes
> Une route a plus de champs que ceux-ci (`filters`, `security`, `deprecated`, `content_optional`), et un module de
> routes accepte aussi un `prefix` et des `filters`. [Acheminer les requêtes](../handle-real-traffic/route-requests.md)
> couvre les déclarations, les gabarits de chemin et l’ordre dans lequel le routeur les essaie.

## 3. Les services et le conteneur

Le contrôleur des livres a besoin de l’étagère : les livres et les auteurs qui ont été ajoutés. Où vit-elle ? Dans un
**service**, un objet que l’application construit une fois, avec la durée de vie dont il a besoin. Le domaine de
l’étagère est maintenant une classe, `Catalogue`, dans `catalogue/service.lua`. Voici sa forme :

```lua
local Catalogue = core.class("Catalogue")

function Catalogue:init() self._authors, self._books, self._isbns = {}, {}, {} end
function Catalogue:add_book(new) ... end -- raises UnknownAuthor, DuplicateIsbn
function Catalogue:find_book(id) ... end -- returns the book, or the 404 problem
```

Ses méthodes sont celles de `catalogue.lua` des pages précédentes, avec l’étagère comme `self` au lieu d’un argument. Il
ne sait toujours rien de HTTP. Qui le construit, et qui le donne au contrôleur ? Le **conteneur**. C’est un objet qui
sait construire chaque service et ce dont chacun a besoin, et qui vérifie tout le graphe avant que quoi que ce soit
s’exécute. Vous **liez** (*bind*) un service sous un nom, avec une **durée de vie** (*lifetime*) : `singleton` est
construit une fois pour le processus, `scoped` une fois par requête, `transient` à chaque fois qu’on le demande.
L’étagère veut une seule étagère pour tout le processus, le catalogue est donc un singleton.

> [!NOTE] Pour en savoir plus : le conteneur
> Une liaison a une clé, une définition (une classe ou une fonction fabrique), une durée de vie et une liste de ce
> qu’elle `requires`. [Utiliser le conteneur](../handle-real-traffic/use-the-container.md) explique les trois durées de
> vie, comment les services `scoped` sont fermés à la fin d’une requête, les avertissements, et comment un test remplace
> un service par un fake.

## 4. Le module fonctionnel : services et routes ensemble

Le module fonctionnel du catalogue liste ce que possède le catalogue : son service et ses contrôleurs.

<!-- example: examples/bookshelf-structured/src/bookshelf/catalogue/init.lua -->
```lua
-- The feature module of the catalogue: its services and its controllers, in
-- one table that the application lists.
local Catalogue = require("bookshelf.catalogue.service")
local AuthorsController = require("bookshelf.catalogue.authors_controller")
local BooksController = require("bookshelf.catalogue.books_controller")

---@type hecate.kernel.FeatureModule
local catalogue = {
  name = "catalogue",
  -- One catalogue for the process: books and authors live in it.
  services = function(container)
    container:bind("catalogue", Catalogue, { lifetime = "singleton" })
  end,
  routes = { AuthorsController, BooksController },
}

return catalogue
```

`services` est une fonction qui reçoit le conteneur et lie les services de la fonctionnalité. `routes` liste les
contrôleurs et les modules de routes. Un module peut aussi lister des `filters` (ils ne s’appliquent qu’à ses routes) et
`requires`.

Le module des statistiques montre `requires`. Les statistiques comptent les livres de chaque auteur, elles ont donc
besoin du catalogue :

<!-- example: examples/bookshelf-structured/src/bookshelf/statistics/init.lua -->
```lua
-- The feature module of the statistics. It reads the catalogue, so it
-- `requires` that module: the kernel starts the catalogue first and refuses
-- the application when the catalogue is missing.
local Statistics = require("bookshelf.statistics.service")
local StatisticsController = require("bookshelf.statistics.controller")

---@type hecate.kernel.FeatureModule
local statistics = {
  name = "statistics",
  requires = { "catalogue" },
  services = function(container)
    container:bind("statistics", Statistics, { lifetime = "singleton", requires = { "catalogue" } })
  end,
  routes = { StatisticsController },
}

return statistics
```

Il y a deux `requires` différents, et il vaut la peine de les séparer. Celui du **module** (`requires = { "catalogue" }`)
dit que le **module** du catalogue doit être démarré avant celui-ci : le noyau ordonne les modules et rejette un module
manquant et un cycle. Celui de la **liaison** dit que le constructeur de `Statistics` reçoit le service lié sous
`"catalogue"` : son `init(catalogue)` l’obtient comme argument. Les dépendances sont écrites, jamais devinées d’après les
noms des paramètres.

## 5. La racine de composition

Quelque part, un morceau de code doit connaître tous les modules et les assembler. C’est la **racine de composition**
(*composition root*). C’est le seul endroit qui connaît toute l’application, et il est court. Voici
`src/bookshelf/init.lua` :

<!-- example: examples/bookshelf-structured/src/bookshelf/init.lua -->
```lua
-- The composition root of bookshelf: the one place that knows every feature
-- module and every service, and puts them together.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local health = require("bookshelf.health")
local request_context = require("bookshelf.request_context")
local settings = require("bookshelf.settings")
local statistics = require("bookshelf.statistics")

local app = {}

--- The options of the application: `options` are those of
--- `hecate.Application`, and win over what this function sets. Without a
--- `configuration` the shelf takes its default settings: `hecate contract
--- export` builds the application that way, and a contract needs no database
--- password.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.ApplicationOptions
function app.options(options)
  options = options or {}
  local configuration = options.configuration
  local shelf_settings = configuration and configuration:get("shelf") or settings.shelf_defaults
  local merged = {
    -- The services of the application itself: its settings, as a service,
    -- so that a controller asks for them like any other.
    services = function(container)
      container:bind("shelf_settings", function() return shelf_settings end, { lifetime = "singleton" })
    end,
    -- The global filters see every request, even one that matches no route.
    filters = { request_context.filter() },
    -- The feature modules, in any order: `requires` decides the order.
    modules = { statistics, health.module(shelf_settings.name), catalogue },
  }
  for key, value in pairs(options) do merged[key] = value end
  return merged
end

--- Builds the application. `options` are those of `app.options`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  return hecate.Application(app.options(options))
end

return app
```

Trois choses méritent d’être remarquées.

- **Les modules sont listés dans n’importe quel ordre**, et les statistiques viennent même en premier. Le noyau les
  ordonne selon `requires` (le catalogue, puis les statistiques, puis les autres dans l’ordre donné).
- **Les réglages sont un service.** Là où la page précédente donnait le `limit` par défaut à un module de routes comme
  argument, ici la racine lie la section `shelf` de la configuration sous `"shelf_settings"`, et un contrôleur la
  demande comme n’importe quel service. Aucun contrôleur ne lit la configuration. Cela veut aussi dire qu’un test peut
  remplacer les réglages sans toucher au contrôleur.
- **La racine a des options, pas un état global caché.** La fonction renvoie les options de `hecate.Application` et
  l’appelant peut en remplacer n’importe laquelle : les tests passent un journaliseur, le point d’entrée de production
  passe le serveur, et l’export du contrat passe l’option `openapi`.

Les `services` de l’application s’exécutent avant les `services` des modules, puis le noyau valide tout le graphe. Les
`filters` globaux enveloppent chaque requête, y compris une qui ne correspond à aucune route. La page suivante de la
partie, sur le contrat, ajoute l’option `openapi` dans `main.lua`.

## 6. Tout est vérifié au démarrage

Une erreur dans l’assemblage doit être trouvée au démarrage de l’application, pas quand le premier client atteint la
route fautive. Le script `tour/structure.lua` montre l’assemblage qui fonctionne, puis qui casse de deux façons.
Lancez-le depuis le répertoire du projet avec `hecate run tour/structure.lua`.

<!-- example: examples/bookshelf-structured/tour/structure.lua -->
```lua
-- How the bookshelf is put together: feature modules, controllers, services
-- and the order in which they start. Run it from the project directory:
-- `hecate run tour/structure.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")
local bookshelf = require("bookshelf")
local statistics = require("bookshelf.statistics")

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

reactor.run(function()
  local client, app = test.boot(bookshelf.options({ logger = quiet }))

  -- The route table that `boot` built, in the order of the modules. The
  -- catalogue starts before the statistics, which require it, although the
  -- application lists the statistics first.
  for _, entry in ipairs(app.entries) do
    print(entry.method, entry.path, entry.name, entry.origin)
    -- Prints: GET	/authors	authors.list	controller AuthorsController
    -- POST	/authors	authors.create	controller AuthorsController
    -- GET	/books	books.list	controller BooksController
    -- GET	/books/{id}	books.show	controller BooksController
    -- POST	/books	books.create	controller BooksController
    -- GET	/statistics	statistics.show	controller StatisticsController
    -- GET	/health	health.check	route module health
  end

  -- Three features, one shelf. The books controller and the statistics
  -- service receive the same catalogue from the container.
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/authors", { json = { name = "Jane Austen" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(json.encode(client:get("/statistics"):read_json(), { pretty = true, canonical = true }))
  -- Prints: {
  --   "authors": 2,
  --   "books": 1,
  --   "per_author": [
  --     {
  --       "author_id": 1,
  --       "books": 1,
  --       "name": "Frank Herbert"
  --     },
  --     {
  --       "author_id": 2,
  --       "books": 0,
  --       "name": "Jane Austen"
  --     }
  --   ]
  -- }

  -- The singleton is one object for the whole process.
  local shelf = app.container:resolve("catalogue")
  print(shelf == app.container:resolve("catalogue"), shelf:authors()[2].name)
  -- Prints: true	Jane Austen

  -- A test replaces a service by its binding name; no controller changes.
  local fake = {
    find_book = function() return hecate.problem.Gone({ detail = "Withdrawn." }) end,
  }
  local faked = test.boot(bookshelf.options({ logger = quiet }), {
    { key = "catalogue", value = fake },
  })
  local gone = faked:get("/books/1")
  print(gone.status, gone:read_json().detail)
  -- Prints: 410	Withdrawn.
end)

-- A module that needs another one: the application refuses to boot without
-- it, and says which. Nothing waits for the first request.
local alone = hecate.Application({ modules = { statistics } })
local _, missing = pcall(alone.boot --[[@as function]], alone)
print(core.name(getmetatable(missing)), missing.context.reason, missing.context.module)
-- Prints: ModuleError	missing_dependency	statistics

-- A controller that names a service nobody bound is refused at boot too.
local Orphan = core.class("Orphan", hecate.Controller)
Orphan.dependencies = { clock = "clock" }
hecate.Controller.route(Orphan, {
  method = "GET", path = "/orphan", name = "orphan.show", action = "show",
})
function Orphan:show() return {} end
core.finalise(Orphan)

local broken = hecate.Application({ routes = { Orphan } })
local _, unbound = pcall(broken.boot --[[@as function]], broken)
print(unbound.context.reason, unbound.context.field)
-- Prints: unknown_dependency	dependencies.clock
```

Lisez les affichages dans l’ordre.

Le premier bloc est la **table de routes** (*route table*) que l’application a construite, dans l’ordre de ses modules :
les contrôleurs du catalogue, puis les statistiques, puis la vérification de santé. Remarquez la dernière colonne :
l’origine de chaque route est un contrôleur ou un module de routes, et les noms (`books.list`, `statistics.show`) sont
ceux qui deviendront l’`operationId` du contrat.

Les statistiques comptent ensuite une étagère que le contrôleur des livres a remplie, ce qui prouve que les deux ont
reçu le même catalogue. La ligne suivante le prouve autrement : le singleton du conteneur est un seul objet. Vient
ensuite le bénéfice de nommer une liaison : un test passe `{ key = "catalogue", value = fake }` à `test.boot`, et le
contrôleur, inchangé, répond maintenant `410 Withdrawn.` à partir du fake. (Le service des statistiques a aussi reçu le
fake, puisqu’il est construit à partir de la liaison.)

Les deux derniers affichages sont les échecs au démarrage. Une application dont le module `statistics` n’a pas le module
qu’il `requires` ne démarre pas : l’erreur est une `ModuleError` avec la raison `missing_dependency`. Un contrôleur qui
nomme un service que personne n’a lié échoue avec `unknown_dependency` à `dependencies.clock`, trouvé **au démarrage**,
pas à la première requête. Un cycle entre modules est refusé de la même façon, tout comme un cycle ou une clé manquante
dans le graphe du conteneur, avec tous les problèmes à la fois.

## 7. Un avertissement sur l’étagère en mémoire

Le catalogue garde ses livres en mémoire, dans un objet par processus. Avec un seul processus, c’est correct. Avec
plusieurs **workers**, ce qui est la valeur par défaut de `hecate serve` en production, chaque worker est un processus
séparé avec une étagère séparée : un livre ajouté par un worker n’est pas vu par les autres, et une requête qui le
demande peut échouer avec un `404` ou un `422` selon le worker qui répond. Exécutez l’étagère avec un seul worker
(`hecate serve --workers 1`, ou la clé `server.workers`) jusqu’à ce que son étagère soit dans une base de données. C’est
une propriété de l’exemple, pas du framework : un service qui garde son état ailleurs n’a pas cette limite.

## Ce que vous avez maintenant

L’étagère a trois modules fonctionnels. Le catalogue et les statistiques possèdent un service et un contrôleur, la
vérification de santé est un module de routes, et une racine les assemble. Un contrôleur reçoit ses services par leur
nom, les réglages sont un service, et une erreur dans l’assemblage arrête le démarrage avec une raison précise. Un test
peut remplacer n’importe quel service par son nom.

## Pour aller plus loin

- [Servir et exporter le contrat](serve-and-export-the-contract.md) : la page suivante. Chaque route que vous avez
  déclarée, avec son `name` et ses `tags`, devient un document OpenAPI que lisent les clients.
- [Avant la mise en production](before-going-to-production.md) : la liste de vérifications qui clôt cette partie, y
  compris ce qui change quand il y a plusieurs workers.
- [Utiliser le conteneur](../handle-real-traffic/use-the-container.md) : durées de vie, services `scoped` fermés à la fin
  d’une requête, validation du graphe, et fakes d’un test en profondeur.
- [Acheminer les requêtes](../handle-real-traffic/route-requests.md) : gabarits de chemin, ordre dans lequel le routeur
  essaie les routes, et autres champs d’une déclaration.
- [Filtres](../handle-real-traffic/filters.md) : attacher l’authentification ou CORS à toute l’application, à un module
  fonctionnel, à un contrôleur ou à une route.
- [Tester une application](../start/test-an-application.md) : les fakes de `test.boot`, comme les utilisent les tests du
  projet.
- [Concepts clés](../discover/key-concepts.md) : où se placent les modules, les contrôleurs et le conteneur dans
  l’ensemble.

## Pour approfondir

### L’ordre des filtres

Les filtres enveloppent l’action de l’extérieur vers l’intérieur. L’ordre est : les filtres globaux de l’application,
puis les filtres du module fonctionnel, puis ceux du contrôleur (son champ `filters`), puis ceux de la route. Les
filtres globaux voient chaque requête, y compris les réponses `404`, `405` et `400` des requêtes qui ne correspondent à
aucune route. Les filtres d’un module fonctionnel ne s’appliquent qu’à ses routes.

### Les options d’un module de routes

`hecate.routes(name, options)` accepte `prefix` (même règle que le préfixe d’un contrôleur) et `filters` (appliqués à
chaque route du module). Un module fonctionnel contient n’importe quel mélange de contrôleurs et de modules de routes
dans `routes`, dans l’ordre où vous les voulez dans la table de routes.

### Ce qu’un contrôleur n’hérite pas

`prefix` et les déclarations de routes appartiennent à la classe qui les déclare : une sous-classe d’un contrôleur
n’hérite ni du préfixe ni des routes de sa superclasse. Une classe peut aussi déclarer ses routes dans un champ
`routes = { spec, ... }` au lieu d’appeler `hecate.Controller.route`.

### Sans modules fonctionnels

Une petite application n’en a pas besoin : `hecate.Application({ routes = { ... } })` accepte directement des modules de
routes et des contrôleurs, comme le faisaient les pages précédentes de cette partie, avec `services` et `filters`.
Passez aux modules fonctionnels quand une deuxième fonctionnalité apparaît, ou quand deux groupes de routes ont besoin
de filtres ou de services différents.
