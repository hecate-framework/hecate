---
description: À quoi sert chaque fichier et chaque dossier d’un projet hecate, comment une requête les traverse, ceux que vous modifiez et ceux que hecate crée pour vous.
order: 4
source_hash: 5d23fda31878fca2
---

# Anatomie d’un projet

*À quoi sert chaque fichier de mon projet, et lesquels vais-je toucher ?*

Vous avez créé le projet bookshelf et vous l’avez modifié sans en lire la plus grande partie. Cette page ouvre chaque
fichier une fois. Quand elle se termine, vous savez où mettre une nouvelle route, une nouvelle clé, un nouveau test,
et pourquoi certains dossiers apparaissent que vous n’avez pas écrits.

## La carte

```mermaid
flowchart TD
    P["bookshelf/"] --> M["hecate.project.lua<br/>manifeste"]
    P --> E["main.lua<br/>point d’entrée"]
    P --> S["src/bookshelf/<br/>application"]
    P --> C["config/<br/>configuration"]
    P --> T["tests/<br/>tests"]
    P --> D["docs/<br/>documentation"]
    P -.-> G["créés par hecate<br/>lua_modules, hecate.lock"]
```

Trois dossiers contiennent ce que vous écrivez tous les jours : `src/`, `tests/` et `config/`. Le manifeste et
`main.lua` changent rarement. La boîte en pointillés contient ce que hecate écrit pour vous.

## Le manifeste : `hecate.project.lua`

Le manifeste dit à la commande `hecate` ce qu’est le projet. C’est un fichier Lua qui renvoie une table :

<!-- example: examples/bookshelf-first-project/hecate.project.lua -->
```lua
return {
  name = "bookshelf",
  version = "0.1.0",
  lua = "5.5",
  dependencies = {
    hecate = "~> 0.1",
  },
  -- Needed by `hecate test` and `hecate doc build`, and not part of what the
  -- application runs on.
  development_dependencies = {
    ["hecate-test"] = "~> 0.1",
    ["hecate-doc"] = "~> 0.1",
  },
  -- `hecate doc build`: the conventional layout (guides in docs/, sources in
  -- src/, the sites in docs/dist/).
  doc = {
    guides_dir = "docs",
    output_dir = "docs/dist",
    sources_dir = "src",
    package_name = "bookshelf",
  },
  contract = { title = "bookshelf", version = "0.1.0" },
}
```

- `name` et `version` identifient le projet. Le nom donne aussi le nom du module Lua qui contient votre application :
  `bookshelf` ici. Un nom tel que `my-api` donne le module `my_api`, parce qu’un nom de module ne peut pas contenir de
  trait d’union.
- `lua` est la ligne de versions de Lua visée par le projet.
- `dependencies` liste les bibliothèques dont le projet a besoin, sous forme de contraintes. `"~> 0.1"` accepte toute
  version `0.1.x`. `hecate install` les résout, les installe dans `lua_modules/` et écrit les versions exactes dans
  `hecate.lock`. Commitez le verrou : avec `hecate install --frozen`, une autre machine obtient exactement les mêmes
  versions.
- `development_dependencies` liste ce dont seul le travail autour de l’application a besoin : `hecate-test` pour `hecate test` et
  `hecate-doc` pour `hecate doc build`. `hecate install` les installe aussi ; l’application ne tourne pas dessus.
- `doc` dit où vit la documentation. Vous pouvez le laisser tel quel.
- `contract` donne le titre et la version que `hecate contract export` écrit dans le document OpenAPI.

## Le point d’entrée : `main.lua`

`hecate serve` exécute ce fichier. Il est court exprès :

<!-- example: examples/bookshelf-first-project/main.lua -->
```lua
-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory (port from PORT, default 8080).
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local config = require("hecate.config")
local bookshelf = require("bookshelf")

-- The configuration: `config/<environment>.lua` and the `HECATE_*`
-- variables (`hecate serve --workers N` sets `HECATE_SERVER__WORKERS`).
-- Declare the keys of the application in `properties`.
local configuration = config.load({ properties = {} })
local port = tonumber(os.getenv("PORT") or "") or 8080
local app = bookshelf.application({ configuration = configuration, server = { host = "127.0.0.1", port = port } })
reactor.run(function() app:serve() end)
```

Il fait cinq choses, dans l’ordre :

1. Il ajoute `src/` aux endroits où Lua cherche des modules, pour que `require("bookshelf")` trouve votre application.
2. Il charge la **configuration** : les clés de l’environnement courant, fusionnés avec les valeurs par défaut et
   avec les variables d’environnement.
3. Il lit le port dans la variable `PORT`, 8080 par défaut.
4. Il construit l’application avec `bookshelf.application`, une fonction qui vous appartient (voir la section
   suivante).
5. Il démarre le **réacteur**, la boucle qui attend les événements réseau et exécute votre code, et demande à
   l’application de servir à l’intérieur. L’appel rend la main quand vous appuyez sur Ctrl+C.

L’hôte `127.0.0.1` rend le serveur joignable depuis votre machine seulement. Pour accepter des connexions d’ailleurs,
par exemple depuis un conteneur, vous fixez `host = "0.0.0.0"`. [Limites, délais et TLS](../ship-it/http-limits-timeouts-and-tls.md)
et [Livrer sur un serveur](../ship-it/deliver-to-a-server.md) expliquent quand et comment.

> [!NOTE] En savoir plus : le réacteur
> Un réacteur permet à un processus de servir beaucoup de connexions à la fois sans fils d’exécution : quand votre code
> attend le réseau ou le disque, il rend la main et une autre requête s’exécute. Vous écrivez un code qui se lit comme
> une ligne droite. [Concepts clés](../discover/key-concepts.md) le dessine, et [Concurrence](../concurrency-and-processes/concurrency.md)
> montre comment l’utiliser vous-même.

## Votre application : `src/bookshelf/`

Ce dossier est le module Lua `bookshelf`. Son `init.lua` est ce que charge `require("bookshelf")` :

<!-- example: examples/bookshelf-first-project/src/bookshelf/init.lua -->
```lua
-- The application of bookshelf: a health check and the books.
local schema = require("hecate.schema")
local hecate = require("hecate")
local books = require("bookshelf.books")

local app = {}

--- The route module of the health check.
---@return hecate.kernel.RouteModule
function app.health_routes()
  local health = hecate.routes("health")
  health:get("/health", {
    name = "health.check",
    summary = "Liveness probe",
    responses = { [200] = schema.object({ status = schema.string() }) },
    action = function() return { status = "ok" } end,
  })
  return health
end

--- The route modules of the application over a store.
---@param store? bookshelf.Store  default: a new, empty store
---@return hecate.kernel.RouteModule[]
function app.routes(store)
  return { app.health_routes(), books.routes(store or books.store()) }
end

--- Builds the application. `options` are those of `hecate.Application`.
---@param options? hecate.kernel.ApplicationOptions
---@return hecate.kernel.Application
function app.application(options)
  local merged = { routes = app.routes() }
  for key, value in pairs(options or {}) do merged[key] = value end
  return hecate.Application(merged)
end

return app
```

Ce fichier est la **racine de composition** : l’unique endroit où les parties sont assemblées en une application.

- `health_routes` déclare le contrôle de santé, une route qui répond `{"status":"ok"}`. Un répartiteur de charge ou un
  script l’appelle pour savoir que le processus est vivant.
- `routes` rassemble les modules de routes. Quand vous ajoutez une fonctionnalité, vous ajoutez ses routes à cette
  liste.
- `application` construit une `hecate.Application` à partir des routes et des options que `main.lua` passe
  (configuration, serveur). Les tests appellent `routes` et démarrent leur propre application. La commande
  `hecate contract export` appelle `application` : c’est pourquoi un projet doit offrir la fonction
  `application(options)` dans le module qui porte son nom.

Les deux autres fichiers du dossier sont les deux que vous avez écrits dans le tutoriel. `schemas.lua` contient les
schémas de l’API, les déclarations de ce qui entre et de ce qui sort. `books.lua` contient les routes des livres et
leurs actions. Ce découpage est une habitude, pas une règle : le framework ne se soucie pas du fichier dans lequel un
schéma ou une route est écrit.

```mermaid
flowchart TD
    M["main.lua"] -->|"require"| I["bookshelf/init.lua"]
    I -->|"routes"| H["route de santé"]
    I -->|"routes"| B["bookshelf/books.lua"]
    B -->|"utilise"| S["bookshelf/schemas.lua"]
```

Les flèches montrent qui a besoin de qui. À l’exécution, une requête suit l’autre sens : le routeur de l’application
trouve la route dans `books.lua`, et les schémas de `schemas.lua` vérifient ce que la route reçoit.

> [!NOTE] En savoir plus : faire grandir la structure
> Un fichier par fonctionnalité suffit pour une petite API. Quand l’application grandit, vous regroupez les routes, les
> services qu’elles utilisent et leur configuration en **modules fonctionnels**. [Construire une application avec des modules fonctionnels](../make-it-serious/build-an-application.md)
> montre la structure, et [Router les requêtes](../handle-real-traffic/route-requests.md) les contrôleurs, l’autre
> façon de déclarer des routes.

## La configuration : `config/`

Le dossier contient un fichier par environnement. Ceux qui sont générés sont identiques :

<!-- example: examples/bookshelf-first-project/config/development.lua -->
```lua
-- Configuration of the development environment
-- (`hecate serve --env development`): one process.
return {
  server = { workers = 1 },
}
```

Un fichier de configuration renvoie une table de clés. `hecate serve --env development` lit celui-ci : l’application
sert donc depuis un seul processus. `config/test.lua` fait de même pour les tests. Il n’y a pas de `production.lua` : la
production utilise les valeurs par défaut, qui démarrent plusieurs processus worker, et les valeurs que vous ne voulez
pas dans un fichier (un mot de passe de base de données, une clé) viennent de variables d’environnement. La configuration
est en couches, par précédence croissante : les valeurs par défaut, puis `config/default.lua` si vous en écrivez un,
puis le fichier de l’environnement, puis les variables d’environnement.

Voyez [Configurer une application](../make-it-serious/configure-an-application.md) pour en savoir plus : les couches,
comment déclarer vos propres clés, comment les secrets sont tenus hors des journaux, et comment l’application refuse de
démarrer sur une valeur incorrecte.

## Les tests : `tests/`

Tout fichier dont le nom se termine par `_test.lua` est un fichier de test. `hecate test` les exécute tous. Le fichier
que vous avez écrit, `tests/books_test.lua`, démarre l’application dans le test et l’appelle comme un client. [Tester une application](test-an-application.md)
va plus loin.

## La documentation : `docs/`

`hecate doc build` transforme les pages Markdown de `docs/maintainer/en/` en un petit site statique, et ajoute une
référence de votre code faite à partir des commentaires de `src/`. Le dossier contient `site.lua`, la configuration du site
(son titre, son chemin de base), et une première page. Ces pages sont écrites pour les personnes qui travaillent sur le
projet. La commande et sa sortie sont dans [Commandes de tous les jours](create-and-run-a-project.md).

## Les fichiers autour

- `README.md` est la première page du projet dans un dépôt. Gardez-le court : ce que fait le projet et comment le
  lancer.
- `.gitignore` liste déjà ce que git ne doit pas suivre : `lua_modules/`, `.hecate/`, `docs/dist/`, et les fichiers qui
  peuvent contenir des secrets (`.env`, `config/local.lua`).

## Ce que hecate crée pour vous

- `lua_modules/` contient les bibliothèques que `hecate install` a téléchargées. On peut le supprimer et le recréer à
  tout moment.
- `hecate.lock` enregistre les versions exactes installées. Vous le commitez.
- `docs/dist/` est l’endroit où `hecate doc build` écrit le site.
- `openapi.json` est le contrat, si vous l’avez exporté. Vous le commitez : `hecate contract diff` le compare avec
  l’application pour vous dire quel changement casse les clients.

Vous ne modifiez aucun d’eux à la main.

## Aller plus loin

- [Commandes de tous les jours](create-and-run-a-project.md) : ce que vous tapez tous les jours : tester, servir avec
  un observateur, exporter le contrat, construire la documentation, tenir les dépendances à jour.
- [Tester une application](test-an-application.md) : les assertions, les fakes, la couverture des routes et les
  vérifications sur des valeurs générées.
- [Valider l’entrée avec des schémas](../make-it-serious/validate-with-schemas.md) : ajoutez des règles aux schémas de
  `schemas.lua` et voyez ce que reçoit le client.
- [Configurer une application](../make-it-serious/configure-an-application.md) : vos propres clés, par
  environnement.
- [Construire une application avec des modules fonctionnels](../make-it-serious/build-an-application.md) : où mettre le
  code d’une deuxième et d’une troisième fonctionnalité.
