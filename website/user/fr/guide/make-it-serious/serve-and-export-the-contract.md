---
description: Donnez le contrat de l’étagère aux personnes et aux outils qui l’appellent - le document OpenAPI 3.1 construit à partir de vos routes, exporté en ligne de commande ou depuis le code, servi par l’application en développement, vérifié avec le lint et comparé à une version plus ancienne pour repérer un changement incompatible.
order: 7
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Servir et exporter le contrat

*D’autres personnes appelleront mon étagère : une équipe mobile, un partenaire, un script. Comment leur donner une description exacte de ce qu’elle accepte et de ce qu’elle répond, et m’assurer de ne pas la casser par accident ?*

Vous avez déjà écrit cette description. Chaque route de l’étagère déclare son nom, les schémas de ses entrées, les
schémas de ses réponses et les problèmes qu’elle peut renvoyer. Cette page montre que ces déclarations **sont** le
**contrat** de l’API (la description lisible par une machine de chaque route, avec ses entrées et ses sorties), dans un
format standard, sans second fichier à tenir à jour. Vous le publiez, vous le vérifiez, et vous le comparez à la version
précédente avant de livrer. Le code est le projet `examples/bookshelf-structured` de
[Construire une application avec des modules fonctionnels](build-an-application.md).

## 1. Une déclaration, plusieurs lecteurs

Le contrat est un document **OpenAPI 3.1** : un fichier JSON qui décrit chaque chemin, chaque méthode, chaque entrée et
chaque réponse d’une API HTTP. OpenAPI est une norme, donc les outils qui le lisent ne sont pas les vôtres : générateurs
de clients, visionneuses de documentation, passerelles d’API, outils de test. Le document est construit à partir de la
table de routes de l’application, par le paquet `hecate.openapi`.

```mermaid
flowchart TD
    R["vos routes<br/>nom, schémas, problèmes"] --> D["document OpenAPI 3.1<br/>construit à partir de la table de routes"]
    D --> E["exporté<br/>openapi.json dans git"]
    D --> S["servi<br/>GET /openapi.json"]
    E --> L["lint<br/>est-il complet ?"]
    E --> F["diff<br/>ai-je cassé un client ?"]
    S --> V["visionneuses et générateurs"]
    E --> V
```

Parce que le document est calculé à partir des mêmes schémas qui valident les requêtes, les deux ne peuvent pas se
contredire. Si vous changez une borne dans un schéma, le serveur et le contrat changent ensemble. Si une route déclare
qu’elle peut répondre `409`, le contrat le dit, et un client généré à partir de lui sait gérer un `409`.

> [!NOTE] Pour en savoir plus : pourquoi une seule source
> [Schémas et contrats](../discover/schemas-and-contracts.md) explique l’idée : un schéma est une valeur que le framework
> peut exécuter, avec laquelle il peut convertir et qu’il peut publier, et ce que la traduction vers JSON Schema ne sait
> pas exprimer.

## 2. Ce que le contrat attend de vous

Presque tout est déjà dans les routes. Trois habitudes rendent le document bon.

- **Nommez chaque route.** Le `name` d’une route est obligatoire. Il devient l’`operationId` de l’opération,
  l’identifiant stable qu’un générateur de clients transforme en nom de fonction. `books.create` est un meilleur nom de
  méthode qu’un `postBooks` généré.
- **Dites ce que fait chaque route.** Un `summary` est une ligne pour les humains. Une route sans `summary` ni
  `description` reçoit un avertissement du lint.
- **Déclarez ce qu’elle répond.** Listez chaque statut dans `responses` : le schéma d’un succès, et une classe de
  problème pour chaque erreur. Une route qui ne déclare rien est signalée comme une erreur. (Le `200` d’une action qui
  ne déclare rien ne suffit pas : un contrat doit dire ce que le client recevra.)

Vous pouvez aussi regrouper les opérations avec des `tags`, comme le font les contrôleurs du projet (`books`, `authors`,
`statistics`, `operations`). Les visionneuses montrent une section par étiquette.

## 3. L’exporter

Le contrat d’une application démarrée est un texte JSON, et `Application:contract(pretty?)` le renvoie. Le texte est
**canonique** : les membres viennent dans un ordre fixe (RFC 8785), de sorte que deux contrats égaux sont des octets
égaux et qu’un diff de deux exports ne montre que de vrais changements. L’appeler avant `boot` lève une erreur, de même
que l’appeler pour une application qui n’a pas d’option `openapi`.

Le script `tour/contract.lua` exporte le contrat de l’étagère et le lit comme le ferait un client. Lancez-le depuis le
répertoire du projet avec `hecate run tour/contract.lua`.

<!-- example: examples/bookshelf-structured/tour/contract.lua -->
```lua
-- The contract of the bookshelf: export it and serve it. Run it from the
-- project directory: `hecate run tour/contract.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the bookshelf on an environment, with the `openapi` option.
local function boot(environment)
  local variables = { HECATE_ENV = environment, HECATE_DATABASE__PASSWORD = "x" }
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  return test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
end

reactor.run(function()
  -- Export: the document of the booted application, as JSON text.
  local _, app = boot("development")
  local contract = json.decode(app:contract())
  print(contract.openapi, contract.info.title, contract.info.version)
  -- Prints: 3.1.0	bookshelf	0.1.0

  local operations = {}
  for path, item in pairs(contract.paths) do
    for method, operation in pairs(item) do
      operations[#operations + 1] = ("%s %s  %s"):format(method:upper(), path, operation.operationId)
    end
  end
  table.sort(operations)
  print(table.concat(operations, "\n"))
  -- Prints: GET /authors  authors.list
  -- GET /books  books.list
  -- GET /books/{id}  books.show
  -- GET /health  health.check
  -- GET /statistics  statistics.show
  -- POST /authors  authors.create
  -- POST /books  books.create

  -- What a client reads about one operation: what it must send, what it may
  -- get back, and under which tag it is listed.
  local create = contract.paths["/books"].post
  local body = create.requestBody.content["application/json"].schema
  print(table.concat(body.required, " "), create.tags[1])
  -- Prints: author_id isbn title	books
  local statuses = {}
  for status in pairs(create.responses) do statuses[#statuses + 1] = status end
  table.sort(statuses)
  print(table.concat(statuses, " "))
  -- Prints: 201 409 422
  print(create.responses["409"].content["application/problem+json"].schema["$ref"])
  -- Prints: #/components/schemas/ProblemDetails

  -- Serve: the development environment answers GET /openapi.json, and the
  -- production environment does not.
  local development = boot("development")
  local served = development:get("/openapi.json")
  print(served.status, served.fields:get("Content-Type"))
  -- Prints: 200	application/json
  local production = boot("production")
  print(production:get("/openapi.json").status)
  -- Prints: 404
end)
```

Lisez les affichages dans l’ordre. La première ligne est l’en-tête du document : la version d’OpenAPI, et le `title` et
la `version` que vous avez donnés dans l’option `openapi` (`info` est obligatoire). Le bloc suivant est la liste des
opérations. Chaque route des trois modules fonctionnels y est, chacune avec l’`operationId` que lui a donné son `name`.
La vérification de santé et les statistiques apparaissent aussi, parce qu’un contrat décrit toute l’API.

Puis une opération en détail, `POST /books`. Le corps doit contenir `author_id`, `isbn` et `title` (l’`year` est
facultative : un client peut l’omettre), et l’opération est listée sous l’étiquette `books`. Les statuts sont `201`, `409`
et `422`, exactement ceux que la route a déclarés, et le `409` a le type de média `application/problem+json` et renvoie
à un schéma partagé, `ProblemDetails`, défini une fois dans le document. Un client généré peut typer cette erreur.

Pour écrire le même document depuis la ligne de commande, vous n’avez besoin que du manifeste. La section `contract` de
`hecate.project.lua` donne le titre et la version, et la commande construit votre application et écrit le document :

```sh
hecate contract export --output openapi.json --pretty
```

La commande charge le module du projet et appelle sa fonction `application(options)` **sans configuration**, avec la
seule option `openapi`, puis la démarre et écrit le résultat. C’est pourquoi l’`application` de l’étagère se replie sur
les réglages par défaut sans configuration : un contrat n’a pas besoin d’un mot de passe de base de données, et un
export en CI ne devrait pas en avoir. Versionnez le fichier : c’est le contrat de la version que vous livrez, et la
comparaison de la section suivante en a besoin.

## 4. Le servir

Une application peut répondre avec son propre contrat. Passez l’option `openapi` à l’application, comme le fait
`main.lua` du projet :

```lua
local app = bookshelf.application({
  configuration = configuration,
  openapi = { info = { title = "bookshelf", version = "0.1.0" } },
})
```

Le document est alors servi par `GET /openapi.json`. Quatre détails comptent :

- **Où.** Par défaut **seulement dans l’environnement `development`** de la configuration. Dans tout autre
  environnement, et quand il n’y a pas de configuration, la route n’existe pas : le dernier affichage du script est un
  `404`. C’est le défaut sûr, parce qu’un contrat dit à un attaquant quelles routes existent. Définissez `enabled = true`
  pour le servir en production volontairement, et `false` pour le désactiver en développement.
- **Quelle route.** `path` (par défaut `/openapi.json`) et `name` (par défaut `openapi`) la déplacent. La route ne fait
  pas partie du document qu’elle sert.
- **Quand il est construit.** À la première requête, puis conservé. Un document qui ne peut pas être construit répond un
  `500` générique, journalisé.
- **Ce qu’il contient.** Outre `info`, l’option accepte `servers` (les URL des déploiements), `tags` (la liste des
  étiquettes avec une description chacune), `external_docs` et `pretty` (un document indenté). Une étiquette listée
  qu’aucune opération n’utilise reçoit un avertissement du lint.

Une visionneuse comme Swagger UI est votre propre câblage : pointez-la sur cette URL. La référence générée de votre
propre code est autre chose : [Documenter votre projet](../handle-real-traffic/document-your-project.md) la couvre.

## 5. Le vérifier : le lint

Un contrat peut être complet ou seulement présent. `openapi.lint(document)` vérifie un document décodé avec les règles
d’un bon contrat et renvoie les **constats** (*findings*), triés par chemin et par règle. La forme en ligne de commande
est `hecate contract lint openapi.json` : elle affiche une ligne par constat et **se termine avec le code `1` quand il y
a une erreur**, vous pouvez donc l’exécuter en CI. Les avertissements ne la font pas échouer.

- Les **erreurs** sont `operation-id-missing` (une opération sans nom), `response-description-missing` et
  `response-undocumented` (une route qui ne déclare aucune réponse).
- Les **avertissements** sont `description-missing` (ni résumé ni description), `example-missing` (une réponse ou un corps
  de requête sans exemple) et `tag-unused` (une étiquette listée qu’aucune opération n’utilise).

Le script `tour/contract_check.lua` vérifie l’étagère avec le lint, puis une route qui a oublié de déclarer ses réponses.
Il compare aussi deux versions, ce qui est la section suivante. Lancez-le avec `hecate run tour/contract_check.lua`.

<!-- example: examples/bookshelf-structured/tour/contract_check.lua -->
```lua
-- Check the contract of the bookshelf: lint it and compare two versions. Run
-- it from the project directory: `hecate run tour/contract_check.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local log = require("hecate.log")
local openapi = require("hecate.openapi")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

-- The project directory, so that the tour runs from anywhere.
local root = debug.getinfo(1, "S").source:match("^@(.*)/tour/[^/]+$") or "."

-- Logging is another page: keep the records of this tour in memory.
local quiet = log.Logger({ sinks = { log.MemorySink() } })
log.set_default(quiet)

--- Boots the bookshelf on an environment, with the `openapi` option.
local function boot(environment)
  local variables = { HECATE_ENV = environment, HECATE_DATABASE__PASSWORD = "x" }
  local configuration = settings.load({
    directory = root .. "/config",
    getenv = function(name) return variables[name] end,
  })
  return test.boot(bookshelf.options({
    configuration = configuration,
    logger = quiet,
    openapi = { info = { title = "bookshelf", version = "0.1.0" } },
  }))
end

reactor.run(function()
  local _, app = boot("development")
  local contract = json.decode(app:contract())

  -- Lint: the contract of the bookshelf has no error. The warnings say that
  -- no response carries an example.
  local errors, warnings = 0, 0
  for _, finding in ipairs(openapi.lint(contract)) do
    if finding.severity == "error" then errors = errors + 1 else warnings = warnings + 1 end
  end
  print(errors, warnings)
  -- Prints: 0	9

  -- A route that declares no response is an error of the contract.
  local draft = hecate.routes("draft")
  draft:get("/draft", { name = "draft.show", action = function() return {} end })
  local unfinished = hecate.Application({
    routes = { draft },
    openapi = { info = { title = "draft", version = "0" } },
  })
  unfinished:boot()
  for _, finding in ipairs(openapi.lint(json.decode(unfinished:contract()))) do
    print(finding.severity, finding.rule, finding.path)
    -- Prints: warning	description-missing	GET /draft
    -- error	response-undocumented	GET /draft
  end

  -- Diff: make `year` required in a copy of the contract. An existing client
  -- that does not send it would now be refused: the change is breaking.
  local later = json.decode(app:contract())
  local later_body = later.paths["/books"].post.requestBody.content["application/json"].schema
  later_body.required[#later_body.required + 1] = "year"
  for _, change in ipairs(openapi.diff(contract, later)) do
    print(change.breaking, change.kind, change.path)
    -- Prints: true	required_added	POST /books requestBody/application/json
  end
end)
```

Le premier affichage dit que le contrat de l’étagère a **0 erreur et 9 avertissements**. Les neuf sont le même
avertissement, pour les neuf endroits (sept réponses et deux corps de requête) qui ne portent pas d’exemple. Ils sont
une invitation à ajouter un `example` à un schéma, pas un défaut.

Le deuxième bloc vérifie une route brouillon déclarée avec un `name` et une action et rien d’autre. Remarquez les deux
constats, dans l’ordre : un avertissement, la route n’a ni `summary` ni `description`, et une **erreur**,
`response-undocumented` : un client ne peut pas savoir ce que répond cette route. Cette erreur est ce qui fait que
`hecate contract lint` se termine avec le code `1`.

## 6. Comparer : ai-je cassé un client ?

Vous savez qu’un changement est incompatible en lisant le contrat, et vous en manquerez un. `openapi.diff(old, new)`
liste les changements entre deux documents et marque chacun comme incompatible ou non, avec la règle qu’un client écrit
pour l’ancien contrat doit continuer à fonctionner. Une nouvelle propriété facultative n’est pas incompatible. Une
nouvelle propriété **obligatoire** dans une requête l’est : l’ancien client ne l’envoie pas. Retirer une propriété
qu’une réponse promettait est incompatible, resserrer une borne d’une entrée l’est aussi, et une documentation reformulée
ne l’est pas.

Le dernier bloc du script fait le deuxième cas. Il copie le contrat et ajoute `year` aux propriétés obligatoires de
`POST /books`. Le diff signale un changement, de genre `required_added`, au corps de requête de `POST /books`, et il est
**incompatible** (*breaking*). Dans un vrai projet, vous n’éditez pas de documents. Vous changez un schéma, et la
commande compare le contrat versionné sur une autre référence git avec l’application telle qu’elle est maintenant :

```sh
hecate contract diff main
```

Elle affiche une ligne par changement, marque ceux qui sont `BREAKING`, et se termine avec le code `1` si l’un d’eux est
incompatible. Exécutez-la à chaque pull request : un changement qui surprendrait vos clients est alors attrapé par une
machine, avant la relecture. `hecate generate workflow contract` écrit le workflow qui le fait.

## 7. Les limites à connaître

- Un segment générique d’une route, `{rest...}`, est documenté comme le paramètre de chemin `{rest}` : OpenAPI n’a pas de
  segment générique, le document ne dit donc pas que le paramètre couvre plusieurs segments.
- Un corps de requête est obligatoire sauf si la route définit `content_optional = true`.
- Le contrat est le contrat **déclaré**. Il ne peut pas dire ce que fait une action au-delà de ses schémas, et une route
  qui lève un problème qu’elle n’a pas listé le répond quand même (le document serait alors incomplet). Déclarez ce que
  vous levez.

## Ce que vous avez maintenant

Les routes de l’étagère sont un contrat que vous pouvez exporter, servir en développement, vérifier et comparer. Une
déclaration manquante est attrapée par le lint, et un changement incompatible par le diff, avant qu’un client voie l’un
ou l’autre.

## Pour aller plus loin

- [Avant la mise en production](before-going-to-production.md) : la liste de vérifications qui clôt cette partie. Elle
  décide, entre autres, si le contrat est servi en production.
- [Valider les entrées avec des schémas](validate-with-schemas.md) : comment un motif Lua devient l’expression régulière
  du contrat, et les mots-clés qui ne peuvent pas être traduits.
- [Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) : les problèmes que
  déclare une route, qui deviennent les réponses d’erreur du contrat.
- [Acheminer les requêtes](../handle-real-traffic/route-requests.md) : la table de routes à partir de laquelle le contrat
  est construit.
- [Documenter votre projet](../handle-real-traffic/document-your-project.md) : la documentation de votre code et de
  l’API HTTP, côte à côte.
- [Rendre le contrat avec Docker Compose](../ship-it/render-the-contract-with-docker-compose.md) : une visionneuse pour le
  document servi, dans un conteneur.
- [Commandes de tous les jours](../start/create-and-run-a-project.md) : `hecate contract export`, `lint` et `diff` parmi
  les autres commandes d’un projet.
