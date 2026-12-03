---
description: Répondez à chaque erreur de l’étagère sous la forme standard des détails de problème de la RFC 9457 - les classes intégrées, les vôtres avec problem.define, renvoyer ou lever un problème, ce qui arrive à une erreur inattendue, des champs d’en-tête en plus, et errors.expose_details.
order: 3
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Répondre aux erreurs avec des détails de problème

*Quand quelque chose tourne mal, que répond mon API, et comment lui faire dire quelque chose d’utile ?*

Votre étagère refuse maintenant les entrées invalides. Mais d’autres choses tournent mal. L’ISBN est valide et déjà sur
l’étagère. Le livre que demande un client n’existe pas. Un bogue lève une erreur. Un client qui reçoit seulement
« erreur » ne peut pas réagir. Cette page fait dire à chaque erreur de l’étagère ce qui s’est passé, sous une forme
standard, sans laisser fuir ce qui doit rester à l’intérieur. Le code est le projet `examples/bookshelf-validated`,
comme dans [Valider les entrées avec des schémas](validate-with-schemas.md).

## 1. Une seule forme pour toutes les erreurs

Une réponse HTTP a déjà un code de statut : `404`, `409`, `500`. Le statut dit la classe de l’erreur. Il ne dit pas
quel livre, ni pourquoi. Les **détails de problème** (*problem details*, [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457))
sont l’objet JSON standard qui le complète, avec le type de média `application/problem+json`. Il a quatre membres sur
lesquels tout client peut compter :

- `type` : un URI qui identifie la sorte de problème (`about:blank` quand le statut dit tout) ;
- `title` : un nom court, lisible par un humain, de la sorte de problème, le même à chaque fois ;
- `status` : le statut HTTP, répété ;
- `detail` : une phrase sur cette occurrence, pour la personne qui la lit.

Un problème peut ajouter ses propres membres, appelés **extensions**. Un client écrit une fois peut gérer les erreurs de
n’importe quelle API qui suit la norme, la vôtre comprise.

Dans hecate, un objet de détails de problème est une [classe](../../reference/glossary.md#object-model-and-architecture)
du modèle objet, et une sous-classe de `hecate.core.Error`. Parce que c’est une erreur, vous pouvez la **renvoyer**
depuis une action ou la **lever** à n’importe quelle profondeur. Dans les deux cas, l’application y répond.

```mermaid
flowchart TD
    A["entrées refusées<br/>par un schéma"] --> P["détails de problème"]
    B["un problème<br/>que vous renvoyez ou levez"] --> P
    C["toute autre erreur<br/>un bogue, une base de données perdue"] --> G["500 générique<br/>aucune cause montrée"]
    G --> P
    P --> R["application/problem+json"]
```

Trois sortes d’erreurs parviennent au client, et toutes les trois partent sous forme de détails de problème. Les refus
des schémas (`422`), vous les avez rencontrés à la page précédente. Les problèmes que vous levez vous-même sont le sujet
de cette page. Et une erreur qui n’est pas un problème devient un `500` générique, ce qu’explique la section 6.

## 2. Utiliser un problème intégré : le livre qui n’est pas là

`hecate.problem` a une classe par statut courant. Le titre de chacune est la formule de motif (*reason phrase*) de son
statut, son `type` est `about:blank`, et son code stable est `hecate.problem.<Name>`.

| Statut | Classe | Statut | Classe |
|---|---|---|---|
| 400 | `BadRequest` | 408 | `RequestTimeout` |
| 401 | `Unauthorized` | 409 | `Conflict` |
| 403 | `Forbidden` | 410 | `Gone` |
| 404 | `NotFound` | 412 | `PreconditionFailed` |
| 405 | `MethodNotAllowed` | 413 | `ContentTooLarge` |
| 406 | `NotAcceptable` | 415 | `UnsupportedMediaType` |
| 422 | `UnprocessableContent` | 429 | `TooManyRequests` |
| 500 | `InternalServerError` | 502 | `BadGateway` |
| 503 | `ServiceUnavailable` | 504 | `GatewayTimeout` |

Vous construisez une occurrence en appelant la classe avec deux champs facultatifs. Dans l’étagère,
`catalogue.find_book` le fait quand un livre manque :

```lua
return hecate.problem.NotFound({
  detail = "No book has this id.",
  extensions = { id = id },
})
```

`detail` est une chaîne que vous écrivez pour le client. Ce n’est jamais un message d’erreur. `extensions` sont des
membres supplémentaires de l’objet JSON. Les noms `type`, `title`, `status`, `detail` et `instance` sont réservés, de même
que tout champ autre que `detail`, `extensions` et `fields` : la classe les refuse avec une `ArgumentError`. Une valeur
que JSON ne peut pas porter (une fonction, une coroutine, un userdata, un nombre qui n’est pas fini) est refusée au
premier niveau de `extensions`. Imbriquée plus profondément, elle transforme la réponse en `500` générique, journalisé
à la gravité `error`.

L’action de `GET /books/{id}` renvoie simplement ce que donne `find_book`, un livre ou un problème. Voyez-le avec
`hecate run tour/not_found.lua` :

<!-- example: examples/bookshelf-validated/tour/not_found.lua -->
```lua
-- A book that is not on the shelf: the action returns a built-in problem.
-- Run it from the project directory: `hecate run tour/not_found.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })

  local missing = client:get("/books/42")
  print(missing.status, missing.fields:get("Content-Type"))
  -- Prints: 404	application/problem+json
  print(json.encode(missing:read_json(), { pretty = true, canonical = true }))
  -- Prints: {
  --   "detail": "No book has this id.",
  --   "id": 42,
  --   "status": 404,
  --   "title": "Not Found",
  --   "type": "about:blank"
  -- }
end)
```

Remarquez le type de média de la réponse et les cinq membres. `title` et `status` viennent de la classe, `detail` et `id`
de votre code, et `type` est `about:blank`, la valeur qui signifie « rien de plus que le statut ». La réponse n’a pas de
membre `instance`.

## 3. Déclarer son propre problème : l’ISBN déjà sur l’étagère

Certaines erreurs appartiennent à votre domaine, et aucune classe intégrée ne les dit. `hecate.problem.define(name, options)`
déclare une classe. Voici `src/bookshelf/problems.lua` :

<!-- example: examples/bookshelf-validated/src/bookshelf/problems.lua -->
```lua
-- The errors of the domain, as problem details (RFC 9457).
local hecate = require("hecate")

local problems = {}

--- A book with this ISBN is already on the shelf.
problems.DuplicateIsbn = hecate.problem.define("DuplicateIsbn", {
  status = 409,
  title = "Duplicate ISBN",
  type = "https://bookshelf.example/problems/duplicate-isbn",
})

--- A book names an author that does not exist.
problems.UnknownAuthor = hecate.problem.define("UnknownAuthor", {
  status = 422,
  title = "Unknown author",
  type = "https://bookshelf.example/problems/unknown-author",
})

return problems
```

Les options disent ce qui est identique à chaque fois que le problème survient :

- `status` est un entier de 400 à 599, ici `409 Conflict` : la requête entre en conflit avec l’état de l’étagère.
- `title` est une chaîne non vide.
- `type` est un URI qui identifie le problème. La valeur par défaut est `about:blank`. Un client peut le comparer pour
  savoir exactement quel problème il a reçu, même si vous reformulez plus tard le titre. Ce n’est pas obligatoirement
  une page qui existe, mais c’est aimable d’en faire une qui documente le problème.
- `code` est le code stable de la classe. Par défaut, c’est `app.problem.<name>`, donc `app.problem.DuplicateIsbn` ici.
  Un code de l’espace de noms `hecate.` appartient au framework et est refusé.

Chacune de ces erreurs lève aussitôt une `ArgumentError`, au chargement du module qui déclare la classe : une faute de
frappe ne peut donc pas attendre la première requête pour être trouvée.

## 4. Renvoyer ou lever

Il y a deux façons de répondre par un problème. Vous le **renvoyez** quand l’action décide elle-même de la réponse,
comme le fait `find_book`. Vous le **levez** avec `error(...)` quand la décision est prise loin dans du code que l’action
appelle, là où faire remonter une valeur à travers chaque fonction serait pénible. Voici le domaine de l’étagère,
`src/bookshelf/catalogue.lua` :

<!-- example: examples/bookshelf-validated/src/bookshelf/catalogue.lua -->
```lua
-- The domain: authors and books, kept in memory. It knows nothing about
-- HTTP; it reports a broken rule by raising a problem, which the framework
-- answers.
local hecate = require("hecate")
local problems = require("bookshelf.problems")

local catalogue = {}

---@class bookshelf.NewBook
---@field title string
---@field isbn string
---@field author_id integer
---@field year? integer

---@class bookshelf.Store
---@field authors table[]  by id
---@field books table[]  by id
---@field isbns table<string, true>  the ISBNs on the shelf

--- A new, empty catalogue.
---@return bookshelf.Store
function catalogue.new()
  return { authors = {}, books = {}, isbns = {} }
end

--- Adds an author.
---@param shelf bookshelf.Store
---@param name string
---@return table author
function catalogue.add_author(shelf, name)
  local author = { id = #shelf.authors + 1, name = name }
  shelf.authors[author.id] = author
  return author
end

--- Adds a book. Raises `UnknownAuthor` or `DuplicateIsbn`.
---@param shelf bookshelf.Store
---@param new bookshelf.NewBook
---@return table book
function catalogue.add_book(shelf, new)
  if not shelf.authors[new.author_id] then
    error(problems.UnknownAuthor({
      detail = "No author has this id.",
      extensions = { author_id = new.author_id },
    }))
  end
  if shelf.isbns[new.isbn] then
    error(problems.DuplicateIsbn({
      detail = "A book with this ISBN is already on the shelf.",
      extensions = { isbn = new.isbn },
    }))
  end
  local book = {
    id = #shelf.books + 1,
    title = new.title,
    isbn = new.isbn,
    author_id = new.author_id,
    year = new.year,
  }
  shelf.books[book.id] = book
  shelf.isbns[book.isbn] = true
  return book
end

--- Finds a book, or returns the 404 problem.
---@param shelf bookshelf.Store
---@param id integer
---@return table|hecate.kernel.problem.ProblemDetails
function catalogue.find_book(shelf, id)
  return shelf.books[id] or hecate.problem.NotFound({ detail = "No book has this id.", extensions = { id = id } })
end

--- The books that match a filter, in the order they were added.
---@param shelf bookshelf.Store
---@param filter { author_id?: integer, from_year?: integer, limit: integer }
---@return table[]
function catalogue.list_books(shelf, filter)
  local list = {}
  for _, book in ipairs(shelf.books) do
    local wanted = (filter.author_id == nil or book.author_id == filter.author_id)
      and (filter.from_year == nil or (book.year ~= nil and book.year >= filter.from_year))
    if wanted then
      list[#list + 1] = book
      if #list == filter.limit then break end
    end
  end
  return list
end

return catalogue
```

Le domaine ne sait rien de HTTP. Il ne construit pas de réponse, ne choisit pas de statut et ne touche à aucune requête.
Il dit quelle règle a été enfreinte, avec les classes de problème de `problems.lua`. `add_book` vérifie d’abord l’auteur,
puis l’ISBN, et lève le problème correspondant. L’action de `POST /books` tient en une ligne : elle appelle
`catalogue.add_book` et répond `201` avec le résultat. Quand l’appel lève, l’action n’atteint jamais la réponse ;
l’application attrape le problème et y répond.

Qui l’attrape ? La **garde** (*guard*), une fonction qui enveloppe chaque requête. Elle se place à l’intérieur des
filtres et autour de l’action, et transforme ce qui s’en échappe en réponse :

```mermaid
flowchart TD
    R["requête"] --> A["action"]
    A --> D["catalogue.add_book"]
    D -->|"error(problem)"| Gd["garde"]
    A -->|"return problem"| Gd
    Gd --> P["409 détails de problème"]
```

Lancez `hecate run tour/domain_errors.lua` :

<!-- example: examples/bookshelf-validated/tour/domain_errors.lua -->
```lua
-- Two rules of the domain, broken: the same ISBN twice, and a book of an
-- author who does not exist. Run it from the project directory:
-- `hecate run tour/domain_errors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local problems = require("bookshelf.problems")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A problem class is declared once, in `problems.lua`. It has a stable code.
print(problems.DuplicateIsbn.code)
-- Prints: app.problem.DuplicateIsbn

reactor.run(function()
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })
  local dune = { title = "Dune", isbn = "9780441172719", author_id = 1 }
  client:post("/books", { json = dune })

  -- The same ISBN a second time: the domain raises DuplicateIsbn.
  local duplicate = client:post("/books", { json = dune })
  print(duplicate.status, duplicate.fields:get("Content-Type"))
  -- Prints: 409	application/problem+json
  print(pretty(duplicate:read_json()))
  -- Prints: {
  --   "detail": "A book with this ISBN is already on the shelf.",
  --   "isbn": "9780441172719",
  --   "status": 409,
  --   "title": "Duplicate ISBN",
  --   "type": "https://bookshelf.example/problems/duplicate-isbn"
  -- }

  -- The refusal changed nothing: the shelf still holds one book.
  print(#client:get("/books"):read_json())
  -- Prints: 1

  -- A book of author 7, who does not exist: the domain raises UnknownAuthor.
  local stranger = { title = "Emma", isbn = "9780141439587", author_id = 7 }
  local unknown = client:post("/books", { json = stranger })
  print(unknown.status, pretty(unknown:read_json()))
  -- Prints: 422	{
  --   "author_id": 7,
  --   "detail": "No author has this id.",
  --   "status": 422,
  --   "title": "Unknown author",
  --   "type": "https://bookshelf.example/problems/unknown-author"
  -- }
end)
```

Lisez les affichages. Le code de la classe est celui qu’a donné la valeur par défaut. Le second ISBN reçoit la réponse
`409` avec le type de média des détails de problème. Remarquez que le `title` et le `type` sont ceux que vous avez
déclarés, et que `detail` et `isbn` sont ceux de cette occurrence : le client peut afficher la phrase et comparer le
`type`. L’étagère contient toujours un livre, parce que la vérification précède la modification. La dernière réponse est
aussi un `422`, mais ce n’est pas le `422` des schémas : son `type` est le vôtre, et elle n’a pas de liste `errors`.
C’est une requête comprise et valide dans sa forme, mais qui renvoie à un auteur qui n’existe pas.

## 5. Dire au contrat quels problèmes une route peut renvoyer

Une route énumère les problèmes qu’elle peut renvoyer dans `responses`, à côté des schémas, comme le fait `books.lua`
pour `POST /books` :

```lua
responses = {
  [201] = schemas.Book,
  [409] = problems.DuplicateIsbn,
  [422] = hecate.problem.UnprocessableContent,
},
```

Cette déclaration est une documentation que publie le contrat : `hecate contract export` liste `409` et `422` pour cette
route, avec le type de média `application/problem+json`, de sorte qu’un client généré à partir du contrat sait les
gérer. Elle ne change rien à l’exécution. Une action peut lever un problème que sa route ne déclare pas, et la réponse
est la même. Mais une route qui cache un statut à son contrat surprend les clients qui se fient au contrat : déclarez
donc ce que vous levez.

## 6. À quoi ressemble un bogue pour le client

Les problèmes ci-dessus sont des erreurs auxquelles vous avez pensé. Et celles auxquelles vous n’avez pas pensé ? Une
faute de frappe, un nil, une base de données qui disparaît. L’erreur n’est pas un problème, la garde ne sait donc pas
quel statut lui donner. Elle répond un `500` générique et écrit la vraie cause dans le journal. Lancez
`hecate run tour/unexpected.lua` :

<!-- example: examples/bookshelf-validated/tour/unexpected.lua -->
```lua
-- A bug in the code: an error that is not a problem. Run it from the project
-- directory: `hecate run tour/unexpected.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local hecate = require("hecate")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A route whose action fails the way a bug or a lost database does. The
-- level 0 leaves out the position of the error in the message.
local flaky = hecate.routes("flaky")
flaky:get("/flaky", {
  name = "flaky.show",
  action = function() error("database connection lost: 10.0.0.5", 0) end,
})

reactor.run(function()
  -- Production: the answer says nothing about the cause.
  local client = test.boot({ routes = { flaky } })
  local failed = client:get("/flaky")
  print(failed.status, pretty(failed:read_json()))
  -- Prints: 500	{
  --   "detail": "The server could not process the request.",
  --   "status": 500,
  --   "title": "Internal Server Error",
  --   "type": "about:blank"
  -- }

  -- Development: `expose_details` adds a `debug` member to the answer.
  local verbose = test.boot({ routes = { flaky }, expose_details = true })
  local debugged = verbose:get("/flaky")
  print(pretty(debugged:read_json().debug))
  -- Prints: {
  --   "error": "string",
  --   "message": "database connection lost: 10.0.0.5"
  -- }
end)
```

La première réponse est celle que reçoit toujours un client. Remarquez ce qu’elle ne dit pas : rien de
`database connection lost`, ni de l’adresse `10.0.0.5`. Le message d’une erreur peut contenir un nom d’hôte, un chemin,
une requête, même un secret. Il n’atteint jamais le client. Il reste sur le serveur, dans le journal, que la garde écrit
par le journaliseur de l’application à la gravité `error`. (Un problème en dessous de 500 est une réponse normale, jamais
journalisée ; un problème à partir de 500 est journalisé à la gravité `error`.) Sans journaliseur ni configuration, la garde écrit
par le journaliseur par défaut de `hecate.log` sur le flux d’erreur standard, si bien qu’un `500` n’est jamais muet.
L’enregistrement porte le message, la classe (`error_class`) et le code (`error_code`) de l’erreur, la méthode, le chemin
sans sa chaîne de requête, et la trace d’appels à l’endroit où l’erreur a été levée.

Le second affichage est pour le développement. Quand `errors.expose_details` vaut `true`, un `500` générique porte un
membre `debug` : le nom de classe de l’erreur (`string` ici, parce que l’erreur est une simple chaîne Lua), son message
et, quand elle est connue, sa trace d’appels. Le `detail` et les extensions d’un problème que vous avez écrit sont
toujours montrés, avec ou sans la clé : vous les avez choisis. La clé vaut `false` par défaut. Ne l’activez que dans
`config/development.lua` et `config/test.lua`. Si elle vaut `true` dans l’environnement `production`, l’application
journalise l’avertissement `expose_details_in_production` au démarrage. La même clé ajoute le `message` de chaque
violation à un `422`. Voir [Configurer une application](configure-an-application.md).

## 7. Ce que fait la garde, en un seul endroit

La garde transforme en réponse ce qui échappe aux filtres et à l’action :

- un **problème**, renvoyé ou levé, répond avec son propre statut, titre, type, détail et extensions ;
- une **erreur de `hecate.http` qui porte un statut client** (un formulaire mal formé, un contenu au-delà de la limite)
  répond ce statut ;
- **toute autre chose** répond un `500` générique.

Le `422` des entrées invalides ne vient pas de la garde : l’étape qui lit les entrées y répond avant l’exécution de
l’action, avec une entrée par [violation](../../reference/glossary.md#types-and-validation), au plus 100. Une
`ValidationError` que lève votre propre code (avec `schema:check` par exemple) ne concerne pas la requête, c’est donc un
`500`. Pour répondre un `422` depuis une action, renvoyez ou levez `UnprocessableContent`. Les erreurs d’annulation et
d’échéance ne sont jamais attrapées : elles appartiennent à la [portée](../../reference/glossary.md#concurrency)
(*scope*) qui les a levées.

> [!NOTE] Pour en savoir plus : le chemin d’une requête
> La garde est un élément d’une chaîne autour de votre action, les filtres (authentification, CORS) se trouvant à
> l’extérieur. [Filtres](../handle-real-traffic/filters.md) explique la chaîne, et un filtre peut répondre un problème
> avant l’exécution de l’action. [Concepts clés](../discover/key-concepts.md) dessine le chemin complet.

## 8. Champs d’en-tête sur un problème

Certaines réponses ont besoin d’un champ d’en-tête. Un `401` porte `WWW-Authenticate`, un `405` porte `Allow`, un `429` ou
un `503` porte `Retry-After` ([RFC 9110](https://www.rfc-editor.org/rfc/rfc9110)). Donnez-les dans `fields`, un nom
associé à une chaîne, ou à une liste de chaînes pour plusieurs lignes de champ :

```lua
return hecate.problem.Unauthorized({
  fields = { ["WWW-Authenticate"] = 'Bearer realm="api"' },
})
```

Les champs vont dans la réponse, jamais dans l’objet JSON ni dans le contrat de la route, et ils s’appliquent à un
problème que vous renvoyez ou levez. Un nom qui n’est pas un jeton (*token*) ou une valeur avec un caractère de contrôle
lève une `ArgumentError` à la construction du problème. Il en va de même pour `Content-Type`, `Content-Length`,
`Transfer-Encoding` et `Connection`, que le noyau fixe lui-même.

## Pour aller plus loin

- [Configurer une application](configure-an-application.md) : la page suivante du parcours. `errors.expose_details`, les
  environnements, et comment une vraie application garde ses réglages et ses secrets.
- [Journaliser des enregistrements structurés](log-structured-records.md) : la garde journalise la vraie cause d’un
  `500`. Apprenez ce que contient un enregistrement, comment garder un contexte et comment cacher les secrets.
- [Filtres](../handle-real-traffic/filters.md) : répondre un `401` ou un `403` avant l’exécution de l’action, avec la
  chaîne qui enveloppe vos routes.
- [Tester une application](../start/test-an-application.md) : faites des assertions sur le statut, le `type` et les
  extensions des problèmes ci-dessus, comme le font les tests du projet.
- [Avant la mise en production](before-going-to-production.md) : la liste de vérifications des détails d’erreur et de la
  journalisation.

## Pour approfondir

### Une requête sans corps

Une route qui déclare `content` exige son corps : une requête sans corps est un `422`, le schéma signalant la valeur
manquante. Pour accepter une requête sans corps, ajoutez `content_optional = true` à la déclaration de la route. L’étape
d’entrée laisse alors passer un corps vide, avec ou sans champ `Content-Type`, et l’action lit `request.content` comme
`nil`. Un corps qui n’est pas vide est validé comme avant : un corps non conforme donne un `422`, un JSON mal formé un
`400`, un autre type de média, ou aucun, un `415`. Le drapeau exige un `content` déclaré et une valeur booléenne ; la
déclaration est refusée autrement, avec la raison `invalid_content_optional`.

### Le journal d’une entrée refusée

L’étape d’entrée journalise chaque réponse qu’elle construit (`422`, `400` et `415`) à `warning`, avec le message
`request refused`, par le même journaliseur que la garde. C’est la ligne `WARNING` que vous avez vue dans les tests.
L’enregistrement contient la `method`, le `path` sans la chaîne de requête, le `status`, une `reason` (`invalid_input`,
`malformed_content`, `unsupported_media_type`, `repeated_content_type` ou `content_too_large`) et, pour un `422`, les
`codes` des violations. Il ne contient jamais une valeur, un nom de paramètre ou un JSON Pointer : une requête peut
porter un identifiant secret, et une clé peut être une donnée personnelle. Une requête dont les entrées sont conformes ne
journalise rien. Tant que `errors.expose_details` vaut `false`, les causes d’une erreur dans l’enregistrement de la garde
sont nommées seulement par classe et par code, jamais par leurs messages.

### Sans le noyau

Une action donnée directement à `hecate.http.Server` n’a pas de garde. Elle construit ses détails de problème avec
`http.problem.response(status, detail?)`, comme le montre
[Servir du HTTP](../handle-real-traffic/serve-http.md#answer-errors-with-problem-details).
