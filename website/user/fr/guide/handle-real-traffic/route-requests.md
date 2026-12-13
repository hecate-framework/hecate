---
description: Faire grandir les routes de la bibliothèque avec des préfixes et une ressource imbriquée, savoir quelle route l’emporte quand plusieurs conviennent, ce que lit un client quand aucune ne convient (404 et 405), comment construire des URL à partir des noms de routes, et quelles erreurs hecate refuse au démarrage.
order: 1
source_hash: ad290ad840801bc2
---

# Acheminer les requêtes

*Une requête arrive, `GET /books/42`. Comment hecate décide-t-il quel code y répond, et que lit le client quand aucun code ne répond ?*

Jusqu’ici, chaque route de la bibliothèque tenait en une seule ligne : une méthode, un chemin, une fonction. L’API va grandir. Les livres reçoivent une couverture et un export, les auteurs ont leurs propres livres. Les chemins commencent à se recouvrir : `/books/export` et `/books/{id}` conviennent tous deux à `GET /books/export`. Cette page explique comment hecate en choisit un, et comment organiser une liste de routes qui s’allonge. Le code est le projet `examples/bookshelf-traffic`, qui prolonge le projet de
[Valider les entrées avec des schémas](../make-it-serious/validate-with-schemas.md).

## Ce que décide le routage

Le routage répond à une seule question : *quelle route sert cette méthode et ce chemin ?* Il n’a aucune autre entrée. Il ne regarde pas le corps, ne valide rien et n’appelle aucun code de votre part. Il choisit, c’est tout.

```mermaid
flowchart TD
    R["GET /books/42"] --> T["routeur<br/>compilé une fois, au démarrage"]
    T -->|"une route convient"| M["200 : la route<br/>et ses paramètres"]
    T -->|"le chemin existe,<br/>pas cette méthode"| N["405 et Allow"]
    T -->|"aucun chemin ne convient"| X["404"]
    T -->|"le chemin est illisible"| B["400"]
    M --> A["le noyau exécute l'action"]
```

Le vocabulaire est réduit. Une **route** est une méthode, un chemin et un nom, plus ce dont le noyau a besoin pour la servir. Le **chemin** d’une route est un [gabarit de chemin](../../reference/glossary.md#http) (*path template*) : des segments littéraux, et des paramètres entre accolades comme `/books/{id}`. La liste de toutes les routes d’une application est sa
[table de routes](../../reference/glossary.md#http) (*route table*). L’[action](../../reference/glossary.md#object-model-and-architecture) (*action*) est la fonction qui sert une route retenue.

Le paquet `hecate.router` fait le choix. Vous l’appelez rarement vous-même : vous déclarez des routes, et l’application les compile en arbre radix au démarrage. Un arbre radix est un arbre de segments de chemin, si bien que trouver une route coûte un accès de table par segment, quel que soit le nombre de routes. Il est compilé une fois et ne change jamais. Une erreur dans la table est découverte au démarrage, avant la première requête.

## Déclarer des routes qui grandissent : préfixes et imbrication

Un module de routes se crée avec `hecate.routes(name)`. Son option `prefix` est placée devant le chemin de chaque route qu’il déclare, de sorte qu’un module entièrement consacré à `/authors` ne répète pas ce mot. Le chemin `"/"` désigne le préfixe lui-même.

Voici le module des auteurs de la bibliothèque, qui compte maintenant quatre routes. La dernière est une **ressource imbriquée** : les livres d’un auteur vivent sous le chemin de l’auteur.

<!-- example: examples/bookshelf-traffic/src/bookshelf/authors.lua -->
```lua
-- The route module of the authors, under the prefix `/authors`: add, list,
-- show, and the books of one author (a nested resource).
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local schemas = require("bookshelf.schemas")

local authors = {}

--- The route module of the authors over a catalogue.
---@param shelf traffic.Store
---@param protect hecate.kernel.Filter  the filter of the routes that write
---@return hecate.kernel.RouteModule
function authors.routes(shelf, protect)
  local routes = hecate.routes("authors", { prefix = "/authors" })

  routes:get("/", {
    name = "authors.list",
    summary = "Lists the authors",
    responses = { [200] = schemas.Authors },
    action = function() return shelf.authors end,
  })

  routes:post("/", {
    name = "authors.create",
    summary = "Adds an author",
    content = { ["application/json"] = schemas.NewAuthor },
    responses = { [201] = schemas.Author, [422] = hecate.problem.UnprocessableContent },
    filters = { protect },
    action = function(request)
      return hecate.respond(201, catalogue.add_author(shelf, assert(request.content).name))
    end,
  })

  -- The same resource from a plain HTML form (urlencoded).
  routes:post("/form", {
    name = "authors.create_from_form",
    summary = "Adds an author from an HTML form",
    responses = {
      [201] = schemas.Author,
      [400] = hecate.problem.BadRequest,
      [415] = hecate.problem.UnsupportedMediaType,
      [422] = hecate.problem.UnprocessableContent,
    },
    filters = { protect },
    action = function(request)
      local name = request:read_form({ max_pairs = 10 }):get("name")
      local ok, violations = schemas.NewAuthor:validate({ name = name })
      if not ok then
        local first = assert(violations)[1]
        return hecate.problem.UnprocessableContent({
          detail = "The form field `name` is not valid: " .. first.code .. ".",
        })
      end
      return hecate.respond(201, catalogue.add_author(shelf, assert(name)))
    end,
  })

  routes:get("/{id}", {
    name = "authors.show",
    summary = "Shows an author",
    parameters = { path = { id = schemas.AuthorId } },
    responses = { [200] = schemas.Author, [404] = hecate.problem.NotFound },
    action = function(request)
      return catalogue.find_author(shelf, assert(request.parameters.path).id)
    end,
  })

  -- A nested resource: the books of one author.
  routes:get("/{id}/books", {
    name = "authors.books",
    summary = "Lists the books of an author",
    parameters = { path = { id = schemas.AuthorId } },
    responses = { [200] = schemas.Books, [404] = hecate.problem.NotFound },
    action = function(request)
      local id = assert(request.parameters.path).id
      if not shelf.authors[id] then return catalogue.find_author(shelf, id) end
      return catalogue.list_books(shelf, { author_id = id, limit = 100 })
    end,
  })

  return routes
end

return authors
```

Quatre choses à remarquer.

- Chaque route a un `name`, et ce nom est obligatoire. Une route n’a pas de nom automatique, car le nom est son identité publique : c’est lui que vous utilisez pour construire l’URL (voir « Construire des URL à partir des noms de routes » plus bas), et il devient l’`operationId` du contrat.
- Un paramètre de chemin est déclaré dans `parameters.path` avec un schéma, comme dans la partie précédente. Le routeur lie le texte du segment, et le noyau le convertit en entier avant que votre action ne s’exécute.
- Le préfixe `/authors` fait partie du chemin complet. `authors.books` est `GET /authors/{id}/books`.
- Un module a un nom pour les diagnostics et aucun autre rôle. Son préfixe est la seule chose qu’il ajoute à ses routes.

> [!NOTE] Pour en savoir plus : deux façons de déclarer des routes
> Un module de routes est le style léger. L’autre est un [contrôleur](../../reference/glossary.md#object-model-and-architecture),
> une classe dont les méthodes sont des actions, avec son propre `prefix`. Les deux produisent la même table de routes.
> [Construire une application avec des modules fonctionnels](../make-it-serious/build-an-application.md) montre les contrôleurs et la façon dont
> le noyau regroupe les routes en modules fonctionnels.

## Voir la table de routes et interroger le routeur

Le script `tour/routes.lua` démarre la bibliothèque et affiche ce que l’application a déclaré, puis demande au routeur quelle route sert quelques requêtes. Lancez-le depuis le répertoire du projet avec `hecate run tour/routes.lua`.

<!-- example: examples/bookshelf-traffic/tour/routes.lua -->
```lua
-- How the bookshelf routes requests: the route table, which route wins, the
-- 404 and 405 answers, and URLs built from route names. Run it from the
-- project directory: `hecate run tour/routes.lua`.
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
  local client, application = test.boot(bookshelf.options())
  local router = assert(application.router)

  -- The route table: what the application declared, compiled at boot.
  for _, route in ipairs(assert(application.entries)) do
    print(("%-6s %-22s %s"):format(route.method, route.path, route.name))
    -- Prints: GET    /health                health.check
    -- GET    /me                    me.show
    -- GET    /authors               authors.list
    -- POST   /authors               authors.create
    -- POST   /authors/form          authors.create_from_form
    -- GET    /authors/{id}          authors.show
    -- GET    /authors/{id}/books    authors.books
    -- GET    /books                 books.list
    -- POST   /books                 books.create
    -- GET    /books/{id}            books.show
    -- GET    /books/export          books.export
    -- POST   /books/import          books.import
    -- PUT    /books/{id}/cover      books.cover.put
    -- GET    /books/{id}/cover      books.cover.get
    -- GET    /books/{id}/details    books.details
  end

  -- Which route serves a request? The router answers with a match.
  local function which(method, path)
    local match = router:match(method, path)
    if match.status == 200 then
      return ("%s %s -> %s %s"):format(method, path, match.route.name, json.encode(match.parameters, { canonical = true }))
    end
    return ("%s %s -> %d %s"):format(method, path, match.status, match.allow and table.concat(match.allow, ", ") or "-")
  end
  print(which("GET", "/books/export"))
  -- Prints: GET /books/export -> books.export {}
  print(which("GET", "/books/42"))
  -- Prints: GET /books/42 -> books.show {"id":"42"}
  print(which("GET", "/books/42/cover"))
  -- Prints: GET /books/42/cover -> books.cover.get {"id":"42"}
  print(which("DELETE", "/books/42"))
  -- Prints: DELETE /books/42 -> 405 GET, HEAD, OPTIONS
  print(which("GET", "/shelves"))
  -- Prints: GET /shelves -> 404 -

  -- The same answers, as a client sees them.
  local missing = client:get("/shelves")
  print(missing.status, pretty(missing:read_json()))
  -- Prints: 404	{
  --   "detail": "No resource matches the request target.",
  --   "status": 404,
  --   "title": "Not Found",
  --   "type": "about:blank"
  -- }
  local refused = client:delete("/books/42")
  print(refused.status, refused.fields:get("Allow"))
  -- Prints: 405	GET, HEAD, OPTIONS
  local options = client:options("/books/42")
  print(options.status, options.fields:get("Allow"))
  -- Prints: 204	GET, HEAD, OPTIONS

  -- Reverse routing: the path of a named route.
  print(router:url_for("authors.books", { id = 2 }))
  -- Prints: /authors/2/books
  print(router:url_for("books.cover.get", { id = 7 }))
  -- Prints: /books/7/cover
end)
```

Lisez d’abord la table. Ce sont les routes de l’application, dans l’ordre des modules qui les ont déclarées. Chaque ligne est une méthode, le chemin complet avec son préfixe et son nom. Vous pouvez donner cette table à un outil de documentation ou au générateur de contrat : c’est une donnée, pas du code.

Viennent ensuite les correspondances. `GET /books/export` est servi par `books.export` sans paramètre, bien que `/books/{id}` conviendrait aussi. `GET /books/42` est servi par `books.show`, et le paramètre `id` est le texte `"42"` : le routeur lie du texte, et l’entier vient plus tard, du schéma. `GET /books/42/cover` trouve la route la plus longue.

### Quelle route l’emporte

Quand plusieurs routes pourraient servir un chemin, le routeur préfère, segment par segment :

1. un segment littéral (`export`) ;
2. un paramètre entouré de texte littéral, le texte le plus long d’abord (`{name}.json`) ;
3. un paramètre simple (`{id}`) ;
4. un joker (`{path...}`, décrit plus bas).

Quand la branche préférée n’a pas de route pour la méthode, le routeur revient à une branche de précédence inférieure. L’ordre dans lequel vous déclarez les routes n’a donc jamais d’importance, et `/books/export` ne demande aucune précaution. Deux routes qui pourraient correspondre au même chemin sans qu’aucune l’emporte, comme `/users/{id}` et `/users/{user}`, sont refusées au démarrage (voir « Erreurs découvertes au démarrage »).

## Gabarits de chemin

Un segment de gabarit est de l’un des trois genres suivants. Les gabarits sont un sous-ensemble de la RFC 6570, niveau 1.

- **Littéral.** `/books` est un chemin littéral. Les segments littéraux distinguent les majuscules des minuscules et peuvent contenir des octets encodés en pourcentage.
- **Paramètre.** `{id}` lie un segment non vide. Du texte littéral peut l’entourer à l’intérieur du segment : `/files/{name}.json` lie `name` à `data` pour `/files/data.json`. Un segment ne contient qu’une seule expression, donc `{a}-{b}` est refusé.
- **Joker.** `{path...}`, en dernier segment, lie le reste du chemin (au moins un segment) comme une seule chaîne. Les `/` qu’elle contient séparent les segments. La notation `...` est propre au routeur, elle ne figure pas dans la RFC 6570.

Un segment littéral coûte un accès de table quel que soit le nombre de routes. Les paramètres avec texte littéral à une même position sont essayés un par un, leur coût croît donc avec leur nombre à cette position.

## Ce que lit le client quand rien ne convient

Les premières réponses qu’un client rencontre ne viennent pas de votre code. La dernière partie du script les montre.

Un chemin qu’aucune route ne possède est un **404**. Un chemin qui existe, mais pas pour cette méthode, est un **405**, et il porte un champ `Allow` qui liste les méthodes qui conviendraient (RFC 9110 section 10.2.1). Les deux sont des détails de problème : le type de média est `application/problem+json` et le corps ne dit rien de l’intérieur de l’application.

Remarquez le `Allow` du 405 : `GET, HEAD, OPTIONS`, bien que `/books/{id}` ne déclare que `GET`. Le routeur répond à deux méthodes pour vous.

- `HEAD` est servi par la route `GET` : même réponse, sans contenu. Déclarez une route `HEAD` pour prendre le relais, ou posez `automatic_head = false`.
- `OPTIONS` reçoit un `204` et `Allow`, ce qu’a affiché la dernière requête du script. Déclarez une route `OPTIONS` pour prendre le relais, ou posez `automatic_options = false` : la réponse est alors un 405.

Voici la liste complète de ce que le routeur peut dire.

| Statut | Signification |
|---|---|
| 200 | une route sert la requête |
| 204 | la réponse automatique à `OPTIONS`, avec `Allow` |
| 400 | le chemin est illisible |
| 404 | aucune route n’a ce chemin |
| 405 | le chemin existe, pas pour cette méthode, avec `Allow` |

Une barre oblique finale ne change pas la route : par défaut `/books` et `/books/` sont le même chemin, et deux routes qui ne diffèrent que par cette barre sont refusées comme ambiguës. L’option `strict_trailing_slash = true` en fait deux chemins, comme le veut la RFC 3986. Dans les deux modes, le routeur ne redirige jamais : un chemin, une réponse.

## Construire des URL à partir des noms de routes

Il faut dire à un client où se trouvent les choses. Si les chemins sont écrits à plusieurs endroits, un renommage casse tout. Demandez plutôt au routeur : `router:url_for(name, parameters)` construit le chemin d’une route nommée. Les valeurs sont encodées en pourcentage, et un joker garde ses barres obliques. Les deux derniers affichages du script le montrent : le chemin des livres de l’auteur 2, et la couverture du livre 7.

`url_for` lève une `ArgumentError` pour un nom inconnu, un paramètre manquant ou inconnu, et pour une valeur qu’aucune requête ne pourrait porter : vide, un octet NUL, ou une valeur qui ferait du segment `.` ou `..`.

Pour la documentation et les outils, `router:list_routes()` liste les routes déclarées dans l’ordre et `router:route_by_name(name)` en trouve une par son nom. Dans une application, le routeur est `application.router`, et `application.entries` contient les entrées de routes construites par le noyau, ce qu’a affiché le script.

## Erreurs découvertes au démarrage

Une table de routes que le routeur refuse lève `router.RouteTableError`, une `ConfigurationError`, au démarrage de l’application : vous ne servez donc jamais avec une table cassée. Son contexte dit pourquoi (`context.reason`), où (`context.index`) et, pour un conflit, avec quelle autre route (`context.other_index`). Les raisons :

- `invalid_route` : pas une table, pas de méthode ou de chemin, un nom incorrect.
- `invalid_method` : pas un jeton de méthode, une liste vide, une méthode répétée.
- `invalid_template` : un gabarit que la grammaire refuse (`context.template_reason` dit pourquoi).
- `duplicate_name` : deux routes avec le même nom.
- `ambiguous_route` : deux routes qui servent la même méthode pour les mêmes chemins sans qu’aucune l’emporte, par exemple `/users/{id}`
  et `/users/{user}`, ou `/f/a{x}` et `/f/{y}b`.

`/books/export` et `/books/{id}` ne sont pas ambiguës : le segment littéral l’emporte. Les routes `/f/a{x}` et `/f/b{x}` ne le sont pas non plus, car aucun segment ne peut convenir aux deux.

## Comment le chemin d’une requête est lu

Le chemin que porte une requête est brut : tel que le client l’a écrit. Le routeur décode chaque segment séparément, et résout les [segments point](../../reference/glossary.md#http) (*dot segments* : `.` et `..`) avant de chercher une correspondance, comme l’exige la RFC 3986. Cela compte, car un chemin est un endroit où se cachent les attaques.

<!-- example: packages/router/examples/hecate.router.path.lua -->
```lua
-- The router reads the raw path of a request: each segment is decoded on its
-- own and dot segments are resolved first.
local router = require("hecate.router")

local routes = router.Router({
  { method = "GET", path = "/files/{name}", name = "file" },
  { method = "GET", path = "/docs/{topic}/index", name = "index" },
})

-- An encoded slash is data: it does not split the segment.
print(routes:match("GET", "/files/reports%2F2026.pdf").parameters.name)
-- Prints: reports/2026.pdf

-- Dot segments never climb above the root and are resolved before matching.
print(routes:match("GET", "/docs/x/../y/./index").parameters.topic)
-- Prints: y
print(routes:match("GET", "/../../files/a").parameters.name)
-- Prints: a

-- A path that cannot be read is a 400, not a 404.
local bad = routes:match("GET", "/files/%zz")
print(bad.status, bad.reason)
-- Prints: 400	malformed_percent_encoding
```

Remarquez ce que montre chaque ligne.

- `%2F` reste à l’intérieur de son segment : une barre oblique encodée est une donnée, pas un séparateur. Un joker refuse même un segment dont le texte décodé contient un `/`, si bien que `..%2F..%2Fsecret` n’atteint jamais une action sous la forme `../../secret`.
- Les segments point sont résolus, et ne remontent jamais au-dessus de la racine : `/../../files/a` est `/files/a`. `%2E` est aussi un point.
- Les segments vides sont conservés : `/a//b` ne correspond pas à `/a/{x}/b`.
- Les segments que le routeur a utilisés sont sur la correspondance (`match.segments`), et le noyau les donne à l’action sous `request.segments`. Testez ceux-là, jamais le `request.path` brut : `/%61dmin/x` et `/admin/x` sont le même chemin pour le routeur, et une vérification sur le texte brut les distinguerait. Ils sont décodés une seule fois : ne les décodez pas de nouveau, sinon `%2541` devient `A`.
- Un chemin illisible est un 400, pas un 404 : une séquence de pourcentage malformée, un octet NUL encodé, ou un chemin qui ne commence pas par `/`.

## Utiliser le routeur seul

Vous pouvez utiliser `hecate.router` sans le noyau, pour un outil ou un test. Il ne dépend que de `hecate.core` et n’a besoin d’aucun module natif. Une route est une table avec une méthode (ou une liste), un chemin et un nom.

<!-- example: packages/router/examples/hecate.router.Router.lua -->
```lua
-- Declare routes as data, compile them once, match requests and build URLs
-- from route names.
local router = require("hecate.router")

local routes = router.Router({
  { method = "GET", path = "/users", name = "users.list" },
  { method = "GET", path = "/users/{id}", name = "users.show" },
  { method = "DELETE", path = "/users/{id}", name = "users.delete" },
  { method = "GET", path = "/users/me", name = "users.me" },
  { method = "GET", path = "/static/{path...}", name = "static" },
})

-- A match carries the route and its parameters, or the status to answer.
local function show(method, path)
  local match = routes:match(method, path)
  if match.status == 200 then
    return method, path, match.route.name, match.parameters.id or match.parameters.path or "-"
  end
  return method, path, match.status, match.allow and table.concat(match.allow, ", ") or "-"
end

print(show("GET", "/users/42"))
-- Prints: GET	/users/42	users.show	42
print(show("GET", "/users/me"))
-- Prints: GET	/users/me	users.me	-
print(show("DELETE", "/users/me"))
-- Prints: DELETE	/users/me	users.delete	me
print(show("POST", "/users/42"))
-- Prints: POST	/users/42	405	DELETE, GET, HEAD, OPTIONS
print(show("GET", "/static/css/site.css"))
-- Prints: GET	/static/css/site.css	static	css/site.css
print(show("GET", "/nothing"))
-- Prints: GET	/nothing	404	-
print(routes:url_for("users.show", { id = "Ada Lovelace" }))
-- Prints: /users/Ada%20Lovelace
```

Remarquez la ligne `405` : `Allow` liste `DELETE, GET, HEAD, OPTIONS` pour `/users/42`, et `/users/me` est un littéral qui l’emporte sur `{id}` pour `GET` mais pas pour `DELETE`, où le routeur revient au paramètre.

## Différences avec les normes et avec les attentes courantes

Le routeur suit la RFC 6570 (gabarits), la RFC 3986 (chemins) et la RFC 9110 (méthodes et `Allow`). Là où il ne le fait pas, l’écart est listé ici avec sa raison. Seule une raison de sécurité ou de performance majeure justifie un écart.

- **RFC 6570, niveaux 2 à 4.** Seulement des expressions de niveau 1 : pas de `{+path}`, `{/path*}`, `{?query}`, pas de modificateurs. Retrouver un gabarit à partir d’une requête n’est pas défini par la RFC 6570, et la chaîne de requête ne fait pas partie d’une route (les schémas la valident). Le niveau 1 est ce qu’un arbre radix peut mettre en correspondance sans ambiguïté.
- **Plusieurs expressions dans un segment.** `{a}-{b}` est refusé au démarrage (`invalid_template`, avec `template_reason` valant `mixed_segment`). Le partage de `x-y-z` entre `a` et `b` est ambigu, et un algorithme qui essaie tous les partages coûte plus qu’un accès de table par segment.
- **Joker.** `{path...}` est la notation propre au routeur, dans le dernier segment seulement, pour un ou plusieurs segments non vides. La RFC 6570 n’a pas de notation pour plusieurs segments. Sous `strict_trailing_slash = true`, il ne correspond pas à un chemin qui se termine par une barre oblique, car cela finit par un segment vide.
- **Valeur vide.** `{id}` ne correspond jamais à un segment vide. La RFC 6570 autorise une expansion vide, mais un identifiant vide n’est pas une valeur qu’on attend d’une route, et un segment vide est une façon classique de brouiller les vérifications de chemin (sécurité).
- **Barre oblique encodée dans un joker.** Un joker refuse un segment dont le texte décodé contient `/` ; `{id}` l’accepte. La RFC 3986 dit que `%2F` est une donnée. L’accepter dans un joker ferait ressembler `..%2F..%2Fsecret` à un chemin qu’une action de fichier prendrait ensuite pour sûr (sécurité).
- **Chemin illisible.** Une séquence de pourcentage malformée ou `%00` donne le statut 400, pas 404. NUL tronque les chaînes en code C et dans les systèmes de fichiers (sécurité).
- **Valeurs de `url_for`.** Il refuse une valeur vide, un octet NUL et une valeur qui forme le segment point `.` ou `..`, que la mise en correspondance ne relirait jamais et que les clients résolvent (sécurité). L’expansion de la RFC 6570 les accepte.
- **UTF-8 invalide.** Une valeur décodée est une suite d’octets, non vérifiée : la RFC 3986 encode des octets en pourcentage et n’exige aucun encodage. La validation revient aux schémas.
- **Barre oblique finale.** `/a` et `/a/` sont le même chemin par défaut, bien que la RFC 3986 les traite comme deux URI. C’est le comportement qu’on attend d’un routeur, et `strict` est à une option de distance.
- **Redirection.** Le routeur ne redirige jamais, par exemple de `/a/` vers `/a` : un chemin, une réponse, sans seconde requête. Une politique de redirection relève de l’application.

## Aller plus loin

- [Servir du HTTP](serve-http.md) : la question suivante. Les routes sont choisies ; comment un serveur démarre-t-il, répond-il et s’arrête-t-il ?
- [Filtres](filters.md) : envelopper les routes avec l’authentification et CORS, ce à quoi les modules imbriqués et préfixés ci-dessus sont prêts.
- [Construire une application avec des modules fonctionnels](../make-it-serious/build-an-application.md) : les contrôleurs, et comment le
  noyau regroupe les modules de routes.
- [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) : la table de routes devient le
  document OpenAPI.
- [Le modèle HTTP](../down-to-the-network/http-model.md) : ce que sont une requête et une réponse sur le fil.
- Référence : [`hecate.router`](../../reference/router/index.md).
