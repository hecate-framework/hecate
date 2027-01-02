---
description: Partir d’un répertoire vide, créer un projet avec hecate new, le lancer, l’appeler avec curl, puis transformer l’exemple généré en votre propre API d’étagère de livres et regarder le contrat suivre.
order: 3
source_hash: 725eceb3952d6aa9
---

# Créer votre premier projet

*Comment passer d’un répertoire vide à ma propre API qui fonctionne ?*

À la fin de cette page, vous avez une petite API qui garde une liste de livres. Vous l’avez créée, lancée, appelée,
modifiée et testée. Il vous faut l’exécutable `hecate` ([installez-le](install-hecate.md) d’abord), `curl`, un
terminal et un éditeur de texte. Rien d’autre : ni Lua, ni LuaRocks.

Cette API est l’**exemple fil rouge** du guide. Les parties suivantes ajoutent la validation, les erreurs, la
configuration et plus encore à cette même étagère de livres.

```mermaid
flowchart TD
    C["curl<br/>(un client)"] -->|"requête HTTP"| A["bookshelf<br/>(votre projet)"]
    A -->|"réponse JSON"| C
    A --- S["les livres<br/>(en mémoire)"]
```

## 1. Créer le projet

Allez dans le répertoire où vivent vos projets et lancez :

```sh
hecate new bookshelf
cd bookshelf
```

`hecate new` écrit un projet complet et affiche ce qu’il a fait :

```text
Created bookshelf from the api template (12 files).
Next: cd bookshelf && hecate install && hecate serve --env development
```

Remarquez que la commande nomme le gabarit, `api`. C’est une petite API qui fonctionne déjà : un contrôle de santé et
une ressource, `items`. Vous transformerez `items` en `books` à l’étape 5.

```mermaid
flowchart TD
    P["bookshelf/"] --> M["hecate.project.lua<br/>le manifeste"]
    P --> E["main.lua<br/>démarre le serveur"]
    P --> S["src/bookshelf/<br/>votre application"]
    P --> T["tests/<br/>ses tests"]
    P --> C["config/<br/>configuration"]
    P --> D["docs/<br/>votre documentation"]
```

Le schéma montre les six éléments que vous allez rencontrer. [Anatomie d’un projet](anatomy-of-a-project.md) dit à quoi
sert chaque fichier. Pour l’instant, il suffit de savoir que votre code est dans `src/bookshelf/` et que `main.lua`
le démarre.

## 2. Installer les dépendances et lancer les tests

Le projet dépend de la bibliothèque `hecate`. `hecate install` la télécharge dans le dossier `lua_modules/` et écrit le
fichier `hecate.lock`, qui enregistre exactement ce qu’il a installé :

```sh
hecate install
hecate test
```

`hecate test` trouve les fichiers de `tests/` et les exécute :

```text
Running 4 test(s)
2026-12-01T10:15:02Z WARNING [hecate] request refused codes={...} method=POST path=/items reason=invalid_input status=422
PASS	tests/bookshelf_test.lua (8 assertions, 0 failed, 0 errored) [....]

4 tests in 1 suite, 8 assertions: 4 passed, 0 failed, 0 errored
```

Remarquez les quatre points : un par test, tous réussis. La ligne `WARNING` n’est pas un échec. Un test envoie exprès un
item invalide, et l’application journalise qu’elle a refusé la requête. Elle écrit la méthode et le chemin, jamais le
contenu envoyé.

## 3. Le lancer

```sh
hecate serve --env development
```

`hecate serve` exécute `main.lua` et le garde en marche. L’option `--env development` sélectionne l’
[**environnement**](../../reference/glossary.md#configuration), le nom d’un profil de déploiement avec son propre fichier de configuration. Le
`config/development.lua` généré demande un seul processus, ce que vous voulez sur un portable. Sans l’option,
l’environnement est `production`, qui démarre plusieurs processus worker.

> [!NOTE] En savoir plus : les environnements
> Un environnement est un nom (`development`, `test`, `production`) qui sélectionne quel fichier de `config/` est lu,
> par-dessus les valeurs par défaut, et des variables d’environnement peuvent surcharger les deux. [Configurer une application](../make-it-serious/configure-an-application.md)
> montre les couches, les secrets et la validation de la configuration au démarrage.

Le serveur vous dit où il écoute :

```text
2026-12-01T10:15:40Z INFORMATIONAL [hecate] http.Server: listening on 127.0.0.1:8080 (loopback only) hint="..."
```

Remarquez `127.0.0.1` et `(loopback only)`. Seule votre propre machine peut joindre le serveur, ce qui est le choix
sûr par défaut. Laissez-le tourner et ouvrez un second terminal.

## 4. L’appeler

Votre API parle HTTP. Un client envoie une **requête** : une méthode (`GET` lit, `POST` crée), un chemin, des champs
d’en-tête et parfois un contenu. Le serveur renvoie une **réponse** : un code d’état (`200` veut dire fait, `404` non
trouvé), des champs d’en-tête et un contenu. Ici, les contenus sont du JSON.

```mermaid
sequenceDiagram
    participant C as curl
    participant A as bookshelf
    C->>A: GET /health
    A-->>C: 200 OK et un contenu JSON
```

Interrogez le contrôle de santé, avec `-i` pour que curl montre aussi l’état et les champs d’en-tête :

```sh
curl -i localhost:8080/health
```

```text
HTTP/1.1 200 OK
Content-Type: application/json
Content-Length: 15
Date: Tue, 01 Dec 2026 10:15:50 GMT

{"status":"ok"}
```

Remarquez la première ligne, `200 OK`, et le champ d’en-tête `Content-Type: application/json` : le framework dit au
client comment lire le contenu. Le contenu est la table Lua `{ status = "ok" }` que la route a renvoyée, écrite en
JSON.

Créez maintenant un item. Vous envoyez du JSON, vous le dites donc avec le champ d’en-tête `Content-Type` :

```sh
curl -s -X POST localhost:8080/items -H 'Content-Type: application/json' -d '{"name":"first"}'
```

```text
{"name":"first","id":1}
```

Remarquez que le serveur a ajouté un `id` et que les membres sont dans un ordre quelconque : les objets JSON n’en ont
pas. Listez les items et montrez-en un :

```sh
curl -s localhost:8080/items
curl -s localhost:8080/items/1
```

```text
[{"name":"first","id":1}]
{"name":"first","id":1}
```

Remarquez que la première réponse est un tableau, la seconde un objet unique. Faites maintenant quelque chose de
faux, et envoyez un nom vide :

```sh
curl -s -X POST localhost:8080/items -H 'Content-Type: application/json' -d '{"name":""}'
```

```text
{"detail":"The request content does not conform to the contract.","errors":[{"code":"min_length","pointer":"/name","source":"content"}],"status":422,"title":"Unprocessable Content","type":"about:blank"}
```

Remarquez trois choses. L’état est `422`, ce qui veut dire que la requête a été comprise mais que son contenu n’est pas
acceptable. Le contenu n’est pas du texte libre : ce sont des [**détails de problème**](../../reference/glossary.md#http),
la forme JSON standard d’une erreur HTTP ([RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)), avec un `title`, un
`status` et un `detail`. Et l’entrée de `errors` dit exactement ce qui ne va pas : la valeur au JSON Pointer `/name` du
`content`, avec le code `min_length`. Votre code ne s’est jamais exécuté : la requête a été refusée avant.

```mermaid
flowchart TD
    R["POST /items<br/>name est vide"] --> V{"le schéma<br/>l’accepte-t-il ?"}
    V -->|"oui"| A["votre action s’exécute"] --> OK["201 et l’item"]
    V -->|"non"| E["détails de problème 422<br/>(votre code ne s’exécute pas)"]
```

> [!NOTE] En savoir plus : les détails de problème
> Toute erreur d’une application hecate a cette forme, avec le type de média `application/problem+json` : une entrée
> refusée, un item manquant, un échec de vos propres règles. [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md)
> montre comment déclarer des erreurs de votre domaine, comme un livre qui existe déjà.

Arrêtez le serveur avec Ctrl+C. Il termine les requêtes en cours, puis se ferme.

## 5. Le faire vôtre : les items deviennent des livres

D’où vient le 422 ? D’une déclaration. L’application dit, une fois, à quoi ressemble un item valide. Vous allez dire à
quoi ressemble un livre valide, en quatre modifications : les schémas, les routes, l’application qui les assemble, et
les tests.

### Les schémas

Un [**schéma**](../../reference/glossary.md#types-and-validation) est la déclaration d’un type : la forme d’une valeur
et les règles qu’elle doit suivre. Le même schéma vérifie ce qui entre, façonne ce qui sort, et décrit l’API dans son
contrat. Ouvrez `src/bookshelf/schemas.lua` et donnez-lui ce contenu :

<!-- example: examples/bookshelf-first-project/src/bookshelf/schemas.lua -->
```lua
-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

schemas.NewBook = schema.object({
  title = schema.string({ min_length = 1, max_length = 120 }),
  author = schema.string({ min_length = 1, max_length = 80 }),
})

schemas.BookId = schema.integer()

schemas.Book = schema.object({
  id = schemas.BookId,
  title = schema.string(),
  author = schema.string(),
})

schemas.Books = schema.array(schemas.Book)

return schemas
```

Lisez-le depuis le haut :

- `NewBook` est ce qu’un client doit envoyer pour ajouter un livre : un objet avec un `title` de 1 à 120 caractères et un
  `author` de 1 à 80. Les deux sont requis, et un objet refuse toute autre propriété.
- `BookId` est un entier. Le chemin `/books/{id}` l’utilise : `/books/abc` est donc refusé avant que votre code ne
  s’exécute.
- `Book` est ce que l’API renvoie : les deux mêmes textes et l’`id` que le serveur a choisi.
- `Books` est un tableau de `Book`, la réponse de la liste.

Pourquoi deux schémas pour un livre ? Un client ne choisit pas l’`id` : ce qui entre et ce qui sort diffèrent donc.

> [!NOTE] En savoir plus : les schémas
> Un schéma est une valeur Lua ordinaire, construite avec des constructeurs comme `string`, `integer`, `object` et
> `array`, et ses options (`min_length`, `maximum`, `pattern`) la restreignent. [Valider l’entrée avec des schémas](../make-it-serious/validate-with-schemas.md)
> ajoute les autres contraintes (un motif pour un ISBN, un intervalle pour une année), un filtre lu dans la chaîne de
> requête, et chaque violation qu’un client peut recevoir.

### Les routes

Une **route** est une méthode, un chemin, les schémas de ce qu’elle prend et donne, et l’
[action](../../reference/glossary.md#object-model-and-architecture) qui fait le travail. Renommez le fichier
`src/bookshelf/items.lua` en `books.lua`, puis donnez-lui ce contenu :

<!-- example: examples/bookshelf-first-project/src/bookshelf/books.lua -->
```lua
-- The route module of the books: add, list and show, over a store that lives
-- in memory. Replace the store with a database when the project needs one.
local hecate = require("hecate")
local schemas = require("bookshelf.schemas")

local books = {}

---@class bookshelf.Store
---@field next_id integer  the id of the last book added
---@field by_id table<integer, table>  the books, by id

--- A new, empty store.
---@return bookshelf.Store
function books.store()
  return { next_id = 0, by_id = {} }
end

--- The route module of the books over `store`.
---@param store bookshelf.Store
---@return hecate.kernel.RouteModule
function books.routes(store)
  local routes = hecate.routes("books")

  routes:get("/books", {
    name = "books.list",
    summary = "Lists the books",
    responses = { [200] = schemas.Books },
    action = function()
      local list = {}
      for id = 1, store.next_id do list[#list + 1] = store.by_id[id] end
      return list
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      local book = store.by_id[assert(request.parameters.path).id]
      if not book then return hecate.problem.NotFound({ detail = "no such book" }) end
      return book
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = { [201] = schemas.Book, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      store.next_id = store.next_id + 1
      local content = assert(request.content)
      local book = { id = store.next_id, title = content.title, author = content.author }
      store.by_id[book.id] = book
      return hecate.respond(201, book)
    end,
  })

  return routes
end

return books
```

Le fichier déclare trois routes dans un [**module de routes**](../../reference/glossary.md#object-model-and-architecture),
un groupe de routes fait avec `hecate.routes`. Chaque déclaration a les mêmes champs :

- `name` identifie la route. Il est requis et devient l’`operationId` du contrat.
- `summary` est une ligne de documentation.
- `parameters` déclare les paramètres du chemin (et, plus tard, de la chaîne de requête), chacun avec un schéma.
- `content` déclare le type de média du contenu qu’un client envoie, avec son schéma. Une route qui déclare `content`
  l’exige.
- `responses` liste les réponses par état : un schéma pour le contenu, ou une classe de problème pour une erreur.
- `action` est la fonction qui fait le travail. Elle reçoit la `request`, et ce qu’elle renvoie devient la réponse.

L’action lit des données déjà valides : `request.parameters.path.id` est un entier et `request.content` a un `title` et
un `author`. (`assert` dit seulement au vérificateur de types que ces champs sont définis.) Ce que l’action renvoie
passe par le schéma de réponse. Une table donne `200` avec du JSON. `hecate.respond(201, book)` choisit un autre état.
Un problème renvoyé par l’action, ici `NotFound`, devient une réponse d’erreur.

```mermaid
flowchart TD
    Q["requête"] --> R["routeur<br/>trouve la route"]
    R --> I["entrées vérifiées<br/>par les schémas"]
    I --> A["votre action"]
    A --> S["réponse<br/>façonnée par son schéma"]
    I -.->|"invalide"| P["détails de problème 422"]
```

Le schéma est le chemin de chaque requête à travers votre code. La flèche en pointillés est le raccourci que prend une
mauvaise entrée. Le magasin (*store*) est deux nombres et une table en mémoire : les livres sont donc perdus quand
l’application s’arrête. Une base de données le remplace quand vous en avez besoin.

### L’application

`src/bookshelf/init.lua` assemble les routes en application. Il n’a besoin que de deux modifications, le nom du module
qu’il requiert et l’appel qui construit les routes :

```lua
local books = require("bookshelf.books")
-- ...
  return { app.health_routes(), books.routes(store or books.store()) }
```

Tout le reste est inchangé : la route de santé, et `application(options)` qui construit une `hecate.Application` à
partir des routes. `main.lua` l’appelle.

### Les tests

Les tests générés parlent encore d’items. Remplacez `tests/bookshelf_test.lua` par un fichier à vous, nommé
`tests/books_test.lua` (supprimez l’ancien) :

<!-- example: examples/bookshelf-first-project/tests/books_test.lua -->
```lua
-- `hecate test` runs this file with `hecate.test`. The first lines let other
-- runners that offer the same case API run it too.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")

local T = test.Case("BooksTest")

--- Boots the application over a new, empty store and gives `body` a client
--- that sends requests to it without opening a socket. `hecate test` runs
--- each test in a reactor already; another runner may not.
local function with_client(body)
  local function run()
    body((require("hecate.test").boot({ routes = bookshelf.routes() })))
  end
  if harness_ok then return reactor.run(run) end
  return run()
end

function T:test_the_health_check_answers_ok()
  with_client(function(client)
    local response = client:get("/health")
    self:assert_equal(200, response.status)
    self:assert_equal("ok", response:read_json().status)
  end)
end

function T:test_a_book_is_added_then_shown_and_listed()
  with_client(function(client)
    local added = client:post("/books", { json = { title = "Dune", author = "Frank Herbert" } })
    self:assert_equal(201, added.status)
    self:assert_equal(1, added:read_json().id)
    local shown = client:get("/books/1"):read_json()
    self:assert_equal("Dune", shown.title)
    self:assert_equal("Frank Herbert", shown.author)
    self:assert_equal(1, #client:get("/books"):read_json())
  end)
end

function T:test_an_unknown_book_is_a_404_problem()
  with_client(function(client)
    local response = client:get("/books/99")
    self:assert_equal(404, response.status)
    self:assert_equal("application/problem+json", response.fields:get("Content-Type"))
  end)
end

function T:test_a_book_without_an_author_is_a_422_problem()
  with_client(function(client)
    local response = client:post("/books", { json = { title = "Dune" } })
    self:assert_equal(422, response.status)
    self:assert_equal("/author", response:read_json().errors[1].pointer)
  end)
end

return T
```

Un fichier de test renvoie un [**cas de test**](../../reference/glossary.md#testing) : une classe dont les méthodes
nommées `test_...` sont les tests. `with_client` démarre toute l’application dans le test et lui donne un client qui
envoie des requêtes sans ouvrir de socket : un test est donc rapide et n’a besoin d’aucun port. Chaque test envoie
ensuite une requête et vérifie la réponse : son état, le type de média, un pointeur dans les détails de problème. Les
lignes du haut qui cherchent `harness.test` permettent à un autre runner de test d’exécuter aussi le fichier ; sous
`hecate test`, elles ne changent rien.

> [!NOTE] En savoir plus : les tests
> `test.boot` remplace aussi des services par des fakes et rapporte quelles routes vos tests n’ont jamais atteintes.
> [Tester une application](test-an-application.md) le couvre, avec les assertions, les filtres et les vérifications de
> propriétés sur des valeurs générées à partir d’un schéma.

Lancez-les :

```sh
hecate test
```

```text
Running 4 test(s)
2026-12-01T10:31:07Z WARNING [hecate] request refused codes={...} method=POST path=/books reason=invalid_input status=422
PASS	tests/books_test.lua (11 assertions, 0 failed, 0 errored) [....]

4 tests in 1 suite, 11 assertions: 4 passed, 0 failed, 0 errored
```

Remarquez que le nom du fichier a changé et qu’il y a maintenant 11 assertions. Le `WARNING` est de nouveau la requête
refusée du test `422`.

## 6. Le relancer et appeler les livres

```sh
hecate serve --env development
```

Dans le second terminal, ajoutez un livre, puis listez les livres :

```sh
curl -s -X POST localhost:8080/books -H 'Content-Type: application/json' -d '{"title":"Dune","author":"Frank Herbert"}'
curl -s localhost:8080/books
```

```text
{"title":"Dune","author":"Frank Herbert","id":1}
[{"title":"Dune","author":"Frank Herbert","id":1}]
```

Remarquez les trois membres d’un livre. Les données de la réponse sont celles que déclare votre schéma, et seulement
celles-là.

Omettez l’auteur, puis demandez un livre qui n’existe pas :

```sh
curl -s -X POST localhost:8080/books -H 'Content-Type: application/json' -d '{"title":"Dune"}'
curl -s localhost:8080/books/99
```

```text
{"detail":"The request content does not conform to the contract.","errors":[{"code":"required","pointer":"/author","source":"content"}],"status":422,"title":"Unprocessable Content","type":"about:blank"}
{"detail":"no such book","status":404,"title":"Not Found","type":"about:blank"}
```

Remarquez que la première erreur est `required` à `/author` : le schéma a rendu l’auteur obligatoire, et vous n’avez
écrit aucun code pour cela. La seconde est le problème `NotFound` que votre action a renvoyé, avec le `detail` que vous
avez écrit.

Deux erreurs sont courantes, voici donc leur allure. Oublier `-H 'Content-Type: application/json'` donne `415
Unsupported Media Type`, parce que la route a déclaré qu’elle lit du JSON et que le serveur ne devine pas. Envoyer la
mauvaise méthode à un chemin, `DELETE /books/1` par exemple, donne `405 Method Not Allowed` avec un champ `Allow` qui
liste les méthodes qui fonctionnent.

## 7. Changer une règle et regarder le contrat suivre

Rouvrez `schemas.lua` et abaissez la limite du titre : changez `max_length = 120` en `max_length = 20` dans `NewBook`.
Arrêtez le serveur, redémarrez-le et envoyez un titre long :

```sh
curl -s -X POST localhost:8080/books -H 'Content-Type: application/json' -d '{"title":"Dune Messiah, the second novel of the cycle","author":"Frank Herbert"}'
```

```text
{"detail":"The request content does not conform to the contract.","errors":[{"code":"max_length","pointer":"/title","source":"content"}],"status":422,"title":"Unprocessable Content","type":"about:blank"}
```

Remarquez le code `max_length` à `/title`. Vous avez changé un nombre et le comportement a changé. Voici maintenant ce
qui rend hecate digne d’être appris. Écrivez le **contrat** de votre API, la description lisible par une machine de
chaque route, avec ses entrées et ses sorties :

```sh
hecate contract export --output openapi.json --pretty
hecate contract lint openapi.json
```

La première commande écrit un document OpenAPI 3.1, le format standard que d’autres outils lisent. Ouvrez-le. Il liste
les chemins `/books`, `/books/{id}` et `/health`, et dans `POST /books` il contient le contenu de requête que vous avez
déclaré (ici sur moins de lignes) :

```json
"schema": {
  "additionalProperties": false,
  "properties": {
    "author": { "maxLength": 80, "minLength": 1, "type": "string" },
    "title": { "maxLength": 20, "minLength": 1, "type": "string" }
  },
  "required": ["author", "title"],
  "type": "object"
}
```

Remarquez `"maxLength": 20` : la nouvelle limite y est déjà, et `422` est parmi les réponses déclarées de la route. Vous
n’avez écrit aucun second fichier. Le serveur et le contrat sont calculés à partir des mêmes schémas : ils ne peuvent
donc pas se contredire. La seconde commande vérifie le document par rapport aux règles d’un bon contrat OpenAPI et se
termine avec un état d’échec quand elle trouve une erreur.

Remettez la limite à 120 avant de continuer, pour que votre projet corresponde aux guides suivants.

> [!NOTE] En savoir plus : le contrat
> Le contrat est plus qu’un fichier : une application peut aussi le servir à un chemin à elle, pour un afficheur, et
> `hecate contract diff` liste ce qu’un changement a cassé pour les clients existants. [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md)
> montre les deux.

## Ce que vous avez maintenant

Vous avez créé un projet à partir de rien, vous l’avez installé, vous avez lancé ses tests, vous l’avez démarré, vous
l’avez appelé avec curl, et vous avez remplacé une ressource générée par la vôtre. Vous avez vu les trois déclarations
qui pilotent tout : schémas, routes et tests. Et vous avez vu qu’une requête invalide est refusée par la déclaration,
avec des détails de problème qui disent quoi corriger, avant que votre code ne s’exécute.

Votre projet est le même que `examples/bookshelf-first-project`, le projet testé que ces pages incluent, si vous
voulez comparer.

## Aller plus loin

- [Anatomie d’un projet](anatomy-of-a-project.md) : à quoi sert chaque fichier et chaque dossier que vous venez
  d’utiliser, et ceux que vous modifierez. Lisez-la ensuite.
- [Commandes de tous les jours](create-and-run-a-project.md) : `hecate test`, `serve`, `contract`, `doc` et les commandes
  qui tiennent vos dépendances à jour.
- [Tester une application](test-an-application.md) : écrire des cas de test, remplacer un service par un fake, et voir
  quelles routes vos tests n’ont jamais atteintes.
- [Valider l’entrée avec des schémas](../make-it-serious/validate-with-schemas.md) : un motif d’ISBN, un intervalle
  d’années, un filtre sur la liste, et chaque violation qu’un client peut recevoir.
- [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) :
  déclarer vos propres erreurs, comme un livre déjà sur l’étagère.
- [Concepts clés](../discover/key-concepts.md) : la carte des idées derrière ce que vous venez d’utiliser.
