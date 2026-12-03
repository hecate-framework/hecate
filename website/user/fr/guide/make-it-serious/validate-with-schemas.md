---
description: Ajoutez de vraies règles à l’API de l’étagère avec hecate.schema - longueurs, motif, intervalle, valeurs facultatives et par défaut, filtre lu dans la chaîne de requête - voyez exactement ce que reçoit un client qui les enfreint, et découvrez le reste du vocabulaire des schémas.
order: 2
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Valider les entrées avec des schémas

*Un client peut envoyer n’importe quoi. Comment m’assurer que mon code ne voit jamais que des données valides, et dire au client ce qu’il doit corriger ?*

Votre étagère refuse déjà un titre vide. Les vraies données obéissent à plus de règles. Un ISBN a 13 chiffres. Une année
n’est pas 12. Une liste peut être filtrée par auteur. Cette page ajoute ces règles à l’étagère, une par une, et montre ce
que reçoit le client chaque fois qu’il en enfreint une. Le code est le projet `examples/bookshelf-validated`, qui
prolonge le projet de [Créer votre premier projet](../start/your-first-project.md).

## 1. Où a lieu la validation

Quand une requête arrive, hecate lit ses entrées (le chemin, la chaîne de requête, le corps), les vérifie avec les
schémas que votre route a déclarés, et seulement alors appelle votre action. Une mauvaise entrée n’atteint jamais votre
code.

```mermaid
flowchart TD
    R["requête"] --> I["lire les entrées<br/>chemin, requête, corps"]
    I --> V{"les schémas<br/>les acceptent-ils ?"}
    V -->|"oui"| A["votre action<br/>reçoit des données valides"]
    V -->|"non"| E["422 détails de problème<br/>une entrée par violation"]
    A --> S["réponse<br/>façonnée par son schéma"]
```

Un [schéma](../../reference/glossary.md#types-and-validation) (*schema*) est la déclaration d’un type : la forme d’une
valeur et les règles qu’elle doit respecter. C’est une valeur Lua ordinaire, construite une fois, qui ne change jamais.
Un même schéma fait trois choses : il **valide** ce qui entre, il **façonne** ce qui sort, et il **décrit** l’API dans le
contrat. Le reste de cette page montre chacune de ces tâches sur l’étagère.

> [!NOTE] Pour en savoir plus : pourquoi un schéma est une valeur
> Parce qu’un schéma est une donnée et non un commentaire, le framework peut l’exécuter, convertir avec lui et le
> publier, et les trois ne peuvent pas se contredire. [Schémas et contrats](../discover/schemas-and-contracts.md)
> explique l’idée, la différence entre valider, convertir (*coerce*) et construire (*build*), et les limites de la
> traduction vers JSON Schema.

## 2. Déclarer les règles d’un livre

Voici le fichier `src/bookshelf/schemas.lua` de l’étagère validée. Un livre a maintenant un ISBN, un auteur et une année
facultative, et les auteurs forment une ressource à part entière.

<!-- example: examples/bookshelf-validated/src/bookshelf/schemas.lua -->
```lua
-- The schemas of the API: the contract of its requests and responses.
local schema = require("hecate.schema")

local schemas = {}

-- An ISBN-13 written without hyphens: 13 digits that start with 978 or 979.
schemas.Isbn = schema.string({ pattern = "^97[89]%d+$", min_length = 13, max_length = 13 })

-- The first printed book is older than 1450; the upper bound leaves room for
-- announcements.
schemas.Year = schema.integer({ minimum = 1450, maximum = 2100 })

schemas.AuthorId = schema.integer({ minimum = 1 })
schemas.BookId = schema.integer({ minimum = 1 })

schemas.NewAuthor = schema.object({
  name = schema.string({ min_length = 1, max_length = 80 }),
})

schemas.Author = schema.object({
  id = schemas.AuthorId,
  name = schema.string(),
})

schemas.Authors = schema.array(schemas.Author)

schemas.NewBook = schema.object({
  title = schema.string({ min_length = 1, max_length = 120 }),
  isbn = schemas.Isbn,
  author_id = schemas.AuthorId,
  year = schema.optional(schemas.Year),
})

schemas.Book = schema.object({
  id = schemas.BookId,
  title = schema.string(),
  isbn = schema.string(),
  author_id = schemas.AuthorId,
  year = schema.optional(schema.integer()),
})

schemas.Books = schema.array(schemas.Book)

-- The filter of `GET /books`: every value of a query string is a text, which
-- the framework converts to the declared type before it validates it.
schemas.BookFilter = {
  author_id = schema.optional(schemas.AuthorId),
  from_year = schema.optional(schemas.Year),
  limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), 20),
}

return schemas
```

Chaque règle est une option d’un constructeur :

- `schema.string` accepte `min_length` et `max_length`. Le titre fait de 1 à 120 caractères, et le nom d’un auteur de 1 à
  80.
- `schema.integer` accepte `minimum` et `maximum`. Un type de base restreint par une règle est un
  [type raffiné](../../reference/glossary.md#types-and-validation) (*refinement type*) : « un entier de 1450 à 2100 ».
  `integer` n’accepte que les nombres entiers, donc `1965.0` est refusé.
- `pattern` restreint une chaîne aux textes qui correspondent à un motif Lua. `^97[89]%d+$` se lit : le début, `97`, un
  `8` ou un `9`, un ou plusieurs chiffres, la fin. Avec la longueur de 13, il décrit un ISBN-13 sans traits d’union. Un
  motif Lua n’est pas une expression régulière : il n’a ni `{13}` ni `|`, ce qui explique que la longueur soit une règle
  séparée.
- `schema.optional` rend facultative une propriété d’un objet. Sans lui, une propriété est obligatoire. `year` est
  facultative.
- `schema.default(inner, value)` rend une propriété facultative et lui donne une valeur quand elle est absente. Le filtre
  ci-dessous l’utilise pour `limit`.
- `schema.object` énumère les propriétés. Un objet refuse une propriété qu’il ne déclare pas, avec la violation
  `additional_properties`. L’option `additional_properties = true` les accepte à la place.

Trois schémas sont déclarés une fois et réutilisés (`Isbn`, `Year`, `AuthorId`). C’est tout l’intérêt de schémas qui
sont des valeurs : la règle d’un ISBN vit à un seul endroit, et la requête comme le filtre la partagent.

Pourquoi `NewBook` et `Book` diffèrent-ils ? Un client ne choisit pas l’`id`, il n’est donc pas dans ce qui entre. Et le
schéma de réponse est volontairement plus lâche : la réponse doit seulement décrire ce que le serveur envoie.

## 3. Ce que lit le client quand il enfreint une règle

Le script `tour/violations.lua` du projet le montre. Lancez-le depuis le répertoire du projet avec
`hecate run tour/violations.lua`. Il commence par le schéma seul. `validate` vérifie une valeur et renvoie toutes les
violations, pas seulement la première.

<!-- example: examples/bookshelf-validated/tour/violations.lua -->
```lua
-- What the schemas of bookshelf refuse, and what the client reads. Run it
-- from the project directory: `hecate run tour/violations.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")
local schemas = require("bookshelf.schemas")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A schema alone: `validate` returns every violation, not only the first.
local content = { title = "", isbn = "12345", author_id = 1, year = 1200 }
local ok, violations = schemas.NewBook:validate(content)
print(ok, #assert(violations))
-- Prints: false	4
for _, violation in ipairs(assert(violations)) do
  print(violation.path, violation.code, violation.message)
  -- Prints: /isbn	min_length	the string is shorter than 13
  -- /isbn	pattern	the string does not match the pattern
  -- /title	min_length	the string is shorter than 1
  -- /year	minimum	the value is less than 1450
end

reactor.run(function()
  -- The client sends requests to the application without a socket.
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })

  -- The same content, sent to the route: the framework answers the 422.
  local refused = client:post("/books", { json = content })
  print(refused.status, refused.fields:get("Content-Type"))
  -- Prints: 422	application/problem+json
  print(pretty(refused:read_json()))
  -- Prints: {
  --   "detail": "The request content does not conform to the contract.",
  --   "errors": [
  --     {
  --       "code": "min_length",
  --       "pointer": "/isbn",
  --       "source": "content"
  --     },
  --     {
  --       "code": "pattern",
  --       "pointer": "/isbn",
  --       "source": "content"
  --     },
  --     {
  --       "code": "min_length",
  --       "pointer": "/title",
  --       "source": "content"
  --     },
  --     {
  --       "code": "minimum",
  --       "pointer": "/year",
  --       "source": "content"
  --     }
  --   ],
  --   "status": 422,
  --   "title": "Unprocessable Content",
  --   "type": "about:blank"
  -- }

  -- Content that conforms reaches the action; the answer is the book.
  local added = client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1 },
  })
  print(added.status, pretty(added:read_json()))
  -- Prints: 201	{
  --   "author_id": 1,
  --   "id": 1,
  --   "isbn": "9780441172719",
  --   "title": "Dune"
  -- }
end)
```

Le premier affichage dit que la valeur n’est pas valide et qu’il y a quatre violations. Regardez la liste qui suit :
chaque violation a un `path`, un **JSON Pointer** ([RFC 6901](https://www.rfc-editor.org/rfc/rfc6901)) qui désigne la
valeur fautive (`/isbn` est la propriété `isbn` de l’objet), un `code` stable, et un `message` pour les humains. L’ISBN a
enfreint deux règles, il apparaît donc deux fois, et la liste est triée par chemin. Les codes sont listés dans
[Mots-clés et formats des schémas](../../reference/schema-keywords-and-formats.md#violation-codes).

Le script envoie ensuite le même contenu à la route. (Les lignes `WARNING` qui s’affichent sur votre écran pendant
l’exécution sont le journal des requêtes refusées, sur le flux d’erreur. Elles ne font pas partie de ce que le script
affiche.) Le client du test envoie des requêtes sans socket, le script n’a donc besoin d’aucun serveur. Remarquez que la
réponse a le type de média `application/problem+json` : ce sont des
[détails de problème](../../reference/glossary.md#http) (*problem details*, [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457)),
la forme standard d’une erreur HTTP. Chaque violation est devenue une entrée de `errors`, avec le `pointer`, le `code`,
et la `source` de la valeur fautive : `content` pour le corps, et `path`, `query`, `header` ou `cookie` pour les autres
entrées. Le client peut afficher chaque message à côté du bon champ de son formulaire.

Deux choses que la réponse ne contient pas. Elle ne contient pas la valeur rejetée : une chaîne de requête ou un corps
peut porter un identifiant secret, et le framework n’en répète jamais un. Et elle ne contient pas le `message` de chaque
violation. La clé `errors.expose_details` active les messages ; ne la définissez que dans `config/development.lua` et
`config/test.lua`.

Les dernières lignes montrent l’autre côté. Un contenu conforme atteint l’action, et la réponse est le livre. Remarquez
que le livre n’a pas de `year` : elle était absente de la requête, et une propriété facultative absente est simplement
omise.

> [!NOTE] Pour en savoir plus : la forme de toutes les erreurs
> Le `422` des entrées est une sorte de détails de problème. Un livre absent est un `404`, un ISBN déjà sur l’étagère
> est un `409`. [Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) montre
> comment déclarer et renvoyer les erreurs de votre propre domaine, et ce que l’application fait de toute autre erreur.

## 4. Filtrer une liste : une chaîne de requête est du texte

Un client demande les livres d’un auteur, ou publiés à partir d’une année, en écrivant
`GET /books?author_id=2&from_year=1900`. Une chaîne de requête est du texte : `1900` arrive sous la forme des
caractères `"1900"`. La **coercition** (*coercion*) convertit un texte en valeur typée, d’après le type que déclare le
schéma. La conversion a lieu avant la validation, et votre action lit des nombres.

La route déclare le filtre dans `parameters.query`, une table de schémas. Voici le module de routes `books.lua` :

<!-- example: examples/bookshelf-validated/src/bookshelf/books.lua -->
```lua
-- The route module of the books: add, list (with a filter) and show.
local hecate = require("hecate")
local catalogue = require("bookshelf.catalogue")
local problems = require("bookshelf.problems")
local schemas = require("bookshelf.schemas")

local books = {}

--- The route module of the books over a catalogue.
---@param shelf bookshelf.Store
---@return hecate.kernel.RouteModule
function books.routes(shelf)
  local routes = hecate.routes("books")

  routes:get("/books", {
    name = "books.list",
    summary = "Lists the books, filtered by author or year",
    parameters = { query = schemas.BookFilter },
    responses = { [200] = schemas.Books, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.list_books(shelf, assert(request.parameters.query))
    end,
  })

  routes:get("/books/{id}", {
    name = "books.show",
    summary = "Shows a book",
    parameters = { path = { id = schemas.BookId } },
    responses = { [200] = schemas.Book, [404] = hecate.problem.NotFound, [422] = hecate.problem.UnprocessableContent },
    action = function(request)
      return catalogue.find_book(shelf, assert(request.parameters.path).id)
    end,
  })

  routes:post("/books", {
    name = "books.create",
    summary = "Adds a book",
    content = { ["application/json"] = schemas.NewBook },
    responses = {
      [201] = schemas.Book,
      [409] = problems.DuplicateIsbn,
      [422] = hecate.problem.UnprocessableContent,
    },
    action = function(request)
      return hecate.respond(201, catalogue.add_book(shelf, assert(request.content)))
    end,
  })

  return routes
end

return books
```

L’action reçoit `request.parameters.query` déjà converti et vérifié : `author_id` et `from_year` sont des entiers ou
`nil`, et `limit` est un entier, 20 quand le client n’a rien envoyé. La route ne parse rien. Le domaine
(`catalogue.lua`) filtre les livres. Il ne sait rien de HTTP.

Lancez `hecate run tour/filter.lua` pour le voir fonctionner. Il ajoute deux auteurs et deux livres, puis demande des
listes.

<!-- example: examples/bookshelf-validated/tour/filter.lua -->
```lua
-- The filter of `GET /books`: a query string is text, the schemas make it
-- typed. Run it from the project directory: `hecate run tour/filter.lua`.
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
  local client = test.boot({ routes = bookshelf.routes() })
  client:post("/authors", { json = { name = "Frank Herbert" } })
  client:post("/authors", { json = { name = "Jane Austen" } })
  client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 },
  })
  client:post("/books", {
    json = { title = "Emma", isbn = "9780141439587", author_id = 2, year = 1815 },
  })

  -- No query string: every book, up to the default `limit` of 20.
  print(#client:get("/books"):read_json())
  -- Prints: 2

  -- `from_year=1900` is the text "1900": it becomes the integer 1900.
  local recent = client:get("/books?from_year=1900")
  print(pretty(recent:read_json()))
  -- Prints: [
  --   {
  --     "author_id": 1,
  --     "id": 1,
  --     "isbn": "9780441172719",
  --     "title": "Dune",
  --     "year": 1965
  --   }
  -- ]

  -- Filters combine, and `limit` caps the list.
  print(#client:get("/books?author_id=2&limit=1"):read_json())
  -- Prints: 1

  -- A text that is not a year, and a parameter nobody declared.
  local bad_year = client:get("/books?from_year=abc")
  print(bad_year.status, pretty(bad_year:read_json().errors))
  -- Prints: 422	[
  --   {
  --     "code": "coercion",
  --     "pointer": "/from_year",
  --     "source": "query"
  --   }
  -- ]
  local unknown = client:get("/books?colour=red")
  print(unknown.status, pretty(unknown:read_json().errors))
  -- Prints: 422	[
  --   {
  --     "code": "additional_properties",
  --     "pointer": "/colour",
  --     "source": "query"
  --   }
  -- ]
end)
```

Lisez les affichages dans l’ordre. Sans chaîne de requête, vous obtenez les deux livres. Avec `from_year=1900`, il ne
reste que Dune : le filtre est appliqué, et les livres reviennent dans l’ordre où ils ont été ajoutés. Les filtres se
combinent, et `limit` plafonne la liste.

Viennent ensuite deux refus. `from_year=abc` ne peut pas être converti en entier : la violation a le code `coercion`, au
pointeur `/from_year`, et sa `source` est `query`, si bien que le client sait que c’était la chaîne de requête et non le
corps. Et `colour=red` est un paramètre que la route n’a jamais déclaré : par défaut, l’application le refuse, avec
`additional_properties`, au lieu de l’ignorer en silence. Ce défaut attrape un paramètre mal orthographié, qui
renverrait sinon une liste non filtrée et passerait pour un bogue du serveur. La clé de configuration `requests.inputs`
définie à `lax` ignore à la place les paramètres non déclarés.

Les champs d’en-tête et les cookies non déclarés ne sont jamais refusés : ils sont écartés.

## 5. Ce que dit la réponse : façonner ce qui sort

La même déclaration façonne la réponse. Une route énumère ses `responses` par statut, et ce que l’action renvoie est
converti avec le schéma de ce statut. Deux conséquences.

D’abord, seuls les attributs déclarés quittent le serveur. Le schéma `Book` a cinq propriétés. Si votre objet de domaine
en gagne plus tard une sixième, un indicateur interne ou un condensat de mot de passe par exemple, elle n’atteint pas le
client tant que vous ne la déclarez pas dans le schéma. C’est la *représentation* du livre, et la conversion s’appelle
`represent`.

Ensuite, dans les environnements `development` et `test`, l’application **valide aussi la réponse** : une action qui
renvoie un livre sans `isbn` répond un `500`, et le journal dit quelle règle elle a enfreinte, de sorte que vous
trouvez le bogue sur votre machine et non en production. En `production`, la vérification est désactivée, parce que le
code est celui que vous avez testé. La clé est `validate_responses`, et elle suit l’environnement tant que vous ne la
définissez pas.

## 6. Le contrat dit la même chose

Les schémas qui refusent un mauvais livre le décrivent aussi à chaque client. `tour/contract.lua` affiche ce que le
contrat dit d’un ISBN :

<!-- example: examples/bookshelf-validated/tour/contract.lua -->
```lua
-- The schema that refuses a book also describes it to a client. Run it from
-- the project directory: `hecate run tour/contract.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local schemas = require("bookshelf.schemas")

-- `to_json_schema` gives the JSON Schema 2020-12 document of a schema: what
-- the contract tells a client about the `isbn` of a new book.
local emitted = schemas.NewBook:to_json_schema()
print(json.encode(emitted.properties.isbn, { pretty = true, canonical = true }))
-- Prints: {
--   "maxLength": 13,
--   "minLength": 13,
--   "pattern": "^97[89][0-9]+$",
--   "type": "string"
-- }

-- Which properties must a client send?
print(table.concat(emitted.required, " "))
-- Prints: author_id isbn title
```

Remarquez le motif : le motif Lua `^97[89]%d+$` est devenu l’expression régulière `^97[89][0-9]+$`, que lisent JSON
Schema et tous les outils OpenAPI. Le framework traduit le sous-ensemble des motifs Lua qui a un équivalent exact et
refuse le reste, dans le contrat, au lieu d’approcher (la liste exacte est dans « Pour approfondir », plus bas). Le
second affichage montre que `year` est la seule propriété facultative. Un client mobile généré à partir du contrat
connaîtra les mêmes règles que le serveur, parce que les deux viennent de `schemas.lua`.

> [!NOTE] Pour en savoir plus : publier le contrat
> `hecate contract export` écrit ces informations pour toute l’API, et une application peut les servir. [Servir et
> exporter le contrat](serve-and-export-the-contract.md) montre les deux, ainsi que le lint qui vérifie le document.

## Pour aller plus loin

- [Répondre aux erreurs avec des détails de problème](map-domain-errors-to-problem-details.md) : la question suivante.
  L’ISBN est valide mais déjà sur l’étagère : comment y répondre ?
- [Configurer une application](configure-an-application.md) : `errors.expose_details`, `requests.inputs` et les autres
  réglages qui changent ce que voit le client, selon l’environnement.
- [Tester une application](../start/test-an-application.md) : testez les refus ci-dessus avec `test.boot`, et générez
  des valeurs valides et invalides à partir des mêmes schémas.
- [Schémas et contrats](../discover/schemas-and-contracts.md) : pourquoi un schéma est une valeur, et quelles sont ses
  limites.
- [Mots-clés et formats des schémas](../../reference/schema-keywords-and-formats.md) : chaque constructeur, chaque option
  et chaque code de violation.

## Pour approfondir

Le reste de cette page sert quand l’étagère a besoin de plus que des objets simples.

### Les quatre verbes d’un schéma

Un schéma a quatre verbes. `validate(value)` renvoie `true` et la valeur, ou `false` et la liste des violations.
`check(value)` est la forme qui lève une erreur : elle renvoie la valeur quand elle est conforme, et sinon lève une
`ValidationError` dont `context.violations` contient la même liste. `coerce(text)` convertit d’abord un texte, puis
valide : c’est ce qui lit une chaîne de requête. `build(content)` valide du JSON décodé, puis fabrique les instances des
classes qui possèdent un schéma. `coerce` et `build` ne lèvent pas d’erreur : ils renvoient `true` et le résultat, ou
`false` et les violations. `validate` ne convertit jamais : `validate("3")` est `false` pour un entier.

Une `ValidationError` levée par votre propre code, par `check` dans une action par exemple, ne concerne pas la requête
reçue : l’application répond `500`, pas `422`. Pour répondre un `422` depuis une action, renvoyez ou levez
`hecate.problem.UnprocessableContent`.

### Les motifs qui ne peuvent pas être émis

`pattern` est un motif Lua. La validation l’utilise tel qu’il est écrit, et le contrat reçoit une expression régulière
ECMA-262.

<!-- example: packages/schema/examples/hecate.schema.string.lua -->
```lua
-- `format` checks well-known string formats. `pattern` is a Lua pattern,
-- translated to an ECMA-262 regular expression when the schema is emitted.
local schema = require("hecate.schema")

print((schema.string({ format = "email" }):validate("ada@example.org")))
-- Prints: true

local sku = schema.string({ pattern = "^%u%u%-%d+$" })
print((sku:validate("AB-42")), (sku:validate("ab-42")))
-- Prints: true	false
print(sku:to_json_schema().pattern)
-- Prints: ^[A-Z][A-Z]-[0-9]+$

-- A pattern that cannot be translated exactly is refused when emitting, never
-- approximated: `%b` and `%f`, and any non-ASCII byte.
for _, pattern in ipairs({ "%bxy", "%f[%w]", "caf\u{e9}" }) do
  local refused = schema.string({ pattern = pattern })
  print((pcall(refused.to_json_schema, refused)))
end
-- Prints: false
-- false
-- false

-- A `logger` reports the pattern at declaration instead.
schema.string({ pattern = "%bxy", logger = { warning = function(_, message) print(message) end } })
-- Prints: schema: pattern "%bxy" cannot be emitted: %b has no exact translation
```

`format` vérifie un format connu : `uuid`, `date`, `date-time`, `email`, `ipv4` ou `uri`. Les motifs Lua peuvent
revenir en arrière (*backtrack*) ; ancrez-les donc avec `^` et `$` et déclarez `max_length` : sans lui, une chaîne de plus
de 65536 octets n’est pas comparée et reçoit une violation `pattern` avec `context.reason` valant `too_long_for_pattern`.
Un motif mal formé comme `ab%` est refusé dès sa déclaration. Les constructions refusées sont `%b`, `%f`, la capture de
position `()`, tout octet non ASCII et une classe complémentée dans un ensemble (`[%W]`). Un schéma qui a un tel motif
valide encore en Lua, mais `to_json_schema()` lève une `ArgumentError` qui dit comment le réécrire : utilisez des
ensembles, des classes, `format`, `min_length` ou `enum`. Pour être prévenu dès la déclaration, passez un `logger`,
n’importe quel objet doté d’une méthode `warning(message, fields)`. Le sous-ensemble est décrit dans
[la spécification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/schemas-and-contracts.md#the-pattern-option).

### Nombres et décimaux

`multiple_of` accepte un diviseur entier strictement positif. Un diviseur fractionnaire comme `0.01` est refusé à la
déclaration : les flottants binaires ne peuvent pas exprimer un pas décimal, de sorte que `19.99` serait rejeté alors
qu’un validateur à arithmétique décimale l’accepte, et le contrat et le validateur seraient en désaccord. Pour limiter
les décimales, utilisez un entier en [unités mineures](../../reference/glossary.md#types-and-validation) (*minor units*,
des centimes), le bon modèle pour l’argent, ou une chaîne avec un `pattern`.

<!-- example: packages/schema/examples/hecate.schema.integer.lua -->
```lua
-- `multiple_of` takes a whole-number divisor. For decimal places, use minor
-- units or a string.
local schema = require("hecate.schema")

local lots = schema.integer({ multiple_of = 5 })
print((lots:validate(15)), (lots:validate(16)))
-- Prints: true	false

-- A fractional divisor is refused at declaration: binary floats cannot
-- express a decimal step.
local declared, err = pcall(schema.number, { multiple_of = 0.01 })
print(declared, tostring(err):match("ArgumentError: ([^;]+)"))
-- Prints: false	schema: number: option multiple_of must be a whole number

-- First alternative: an integer in minor units, here cents (1999 is 19.99).
local cents = schema.integer({ minimum = 0 })
print((cents:validate(1999)))
-- Prints: true

-- Second alternative: a string with exactly two decimals.
local price = schema.string({ pattern = "^%d+%.%d%d$" })
print((price:validate("19.99")), (price:validate("19.9")))
-- Prints: true	false
```

### Donner un schéma à une classe

Une classe d’application peut posséder le schéma de ses instances. Ce schéma est un
[schéma lié à une classe](../../reference/glossary.md#types-and-validation) (*class-bound schema*) : la classe possède
son nom, et `build` fabrique des instances de la classe au lieu de tables simples. Pour en lier un, déclarez l’
[interface](../../reference/glossary.md#object-model-and-architecture) `schema.Representable` dans les options de la
classe, écrivez la fonction de niveau classe `schema()` qui renvoie le schéma, et utilisez `schema.of(Class)` partout où
la classe est une partie d’un autre schéma.

<!-- example: packages/schema/examples/hecate.schema.of.lua -->
```lua
-- A class owns the schema of its instances: the interface
-- `schema.Representable` requires a class-level `schema()`, and
-- `schema.of(Class)` uses the class wherever it is a part of another schema.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Representable = schema.Representable

local Address = core.class("Address", nil, { implements = { Representable } })
function Address.schema()
  return schema.object({ street = schema.string(), city = schema.string() })
end
core.finalise(Address)

local User = core.class("User", nil, { implements = { Representable } })
function User.schema()
  return schema.object({ name = schema.string(), address = schema.of(Address) })
end
core.finalise(User)

-- A class that declares the interface without `schema()` cannot be finalised.
local Incomplete = core.class("Incomplete", nil, { implements = { Representable } })
print((pcall(core.finalise, Incomplete)))
-- Prints: false

-- `schema.of` refuses a class that does not declare the interface, even when
-- it has a `schema` function.
local Plain = core.class("Plain")
function Plain.schema() return schema.object({}) end
core.finalise(Plain)
print((pcall(schema.of, Plain)))
-- Prints: false

local ok, user = schema.of(User):build({ name = "Ada", address = { street = "1 Main St", city = "Paris" } })
print(ok, core.is_instance_of(user, User), core.is_instance_of(user.address, Address))
-- Prints: true	true	true

-- The emission names each class once, in `$defs`, and refers to it.
local document = schema.of(User):to_json_schema()
print(document["$ref"], document["$defs"].User.properties.address["$ref"])
-- Prints: #/$defs/User	#/$defs/Address
```

Déclarer l’interface est obligatoire : `finalise` lève une `ConformanceError` pour une classe qui la déclare sans
fonction `schema`, et `schema.of` refuse une classe qui ne la déclare pas, avec une `ArgumentError`. L’émission place la
définition une seule fois dans le `$defs` racine sous le nom de la classe, et utilise un `$ref` à chaque usage. Les
classes peuvent se référer les unes aux autres ou à elles-mêmes.

`build(content, { method })` valide du JSON décodé, puis fabrique l’instance de chaque partie liée à une classe, dans les
propriétés, les tableaux, les tables associatives et les unions. L’`init` de la classe n’est pas appelé. Un attribut
absent, ou un `null` explicite, vaut `nil` dans l’instance. Les instances d’une `value_class` sont construites figées.
`method` vaut `"POST"` ou `"PUT"` (strict, par défaut) ou `"PATCH"`.

`build(texts, { coerce = true })` convertit les textes d’une chaîne de requête avec les règles de `coerce` et construit
l’instance en un seul appel. Les valeurs par défaut s’appliquent une fois, lors de la conversion, et jamais pour un
PATCH. `coerce` doit être un booléen.

<!-- example: packages/schema/examples/hecate.schema.Schema.build.lua -->
```lua
-- Build an instance of a class from the texts of a query string: convert,
-- validate, apply defaults.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Filter = core.class("Filter", nil, { implements = { schema.Representable } })
function Filter.schema()
  return schema.object({
    status = schema.default(schema.string(), "open"),
    limit = schema.default(schema.integer({ minimum = 1, maximum = 100 }), 20),
    tags = schema.optional(schema.array(schema.string())),
    archived = schema.optional(schema.boolean()),
  })
end
core.finalise(Filter)

local filters = schema.of(Filter)

-- Every value of a query string is a text: `coerce = true` converts it
-- before building.
local _, filter = filters:build({ limit = "5", tags = "a,b", archived = "true" }, { coerce = true })
print(core.is_instance_of(filter, Filter), filter.status, filter.limit, #filter.tags, filter.archived)
-- Prints: true	open	5	2	true
print(schema.sent(filter, "limit"), schema.sent(filter, "status"))
-- Prints: true	false

-- A text that cannot be converted is a violation with the path of the
-- parameter.
local ok, violations = filters:build({ limit = "many" }, { coerce = true })
print(ok, violations[1].path, violations[1].code)
-- Prints: false	/limit	coercion
```

### Valeurs par défaut, et différence entre inchangé et effacé

`schema.default(inner, value)` donne à une propriété absente une copie profonde neuve de la valeur par défaut, si bien
qu’aucune table n’est partagée entre les requêtes et que le contenu que vous avez passé n’est jamais modifié. La valeur
par défaut doit être conforme à `inner`, ce qui est vérifié à la déclaration. Un `null` explicite reste `null` et ne
prend jamais la valeur par défaut, et `validate` ne fournit jamais de valeur.

Dans un PATCH, un attribut absent veut dire inchangé et un `null` explicite veut dire effacé. Les deux laissent
l’attribut à `nil` dans l’instance. L’[ensemble de présence](../../reference/glossary.md#types-and-validation)
(*presence set*), les noms des attributs qui étaient dans le contenu, permet de les distinguer : lisez-le avec
`schema.sent(instance, name)`. Il est vrai quand l’attribut était dans le contenu, `null` compris, et faux pour un
attribut rempli par une valeur par défaut ou pour une valeur que `build` n’a pas fabriquée. Un PATCH assouplit
seulement les propriétés obligatoires de l’objet de premier niveau : les objets imbriqués restent stricts, et un `null`
échoue sauf si la propriété est `nullable`.

<!-- example: packages/schema/examples/hecate.schema.sent.lua -->
```lua
-- For a PATCH, `schema.sent` tells an attribute left unchanged from one that
-- was cleared.
local core = require("hecate.core")
local json = require("hecate.json")
local schema = require("hecate.schema")

local Profile = core.class("Profile", nil, { implements = { schema.Representable } })
function Profile.schema()
  return schema.object({
    name = schema.string(),
    bio = schema.optional(schema.nullable(schema.string())),
  })
end
core.finalise(Profile)

local profiles = schema.of(Profile)

-- The attribute is absent: unchanged.
local _, unchanged = profiles:build({ name = "Ada" }, { method = "PATCH" })
print(unchanged.bio, schema.sent(unchanged, "bio"))
-- Prints: nil	false

-- The attribute is an explicit null: cleared. Both leave `bio` nil.
local _, cleared = profiles:build({ bio = json.null }, { method = "PATCH" })
print(cleared.bio, schema.sent(cleared, "bio"), schema.sent(cleared, "name"))
-- Prints: nil	true	false

-- A PATCH relaxes the required properties of the top-level object only.
print((profiles:build({}, { method = "POST" })))
-- Prints: false
print((profiles:build({}, { method = "PATCH" })))
-- Prints: true

-- A value that `build` did not make has sent nothing, and `sent` does not
-- raise.
print(schema.sent({ name = "Ada" }, "name"))
-- Prints: false
```

### Représenter une instance

[`represent`](../../reference/glossary.md#types-and-validation) est l’autre sens de `build` : il transforme une instance
en valeurs simples que `json.encode` sait écrire, sa
[représentation](../../reference/glossary.md#types-and-validation). Une partie liée à une classe devient une table
simple des attributs que son schéma déclare, et seulement ceux-là, de sorte qu’un `password` que le schéma ne déclare pas
n’apparaît jamais.

<!-- example: packages/schema/examples/hecate.schema.Schema.represent.lua -->
```lua
-- Represent an instance for a response: declared attributes only, enumeration
-- members as names, then encode.
local core = require("hecate.core")
local json = require("hecate.json")
local schema = require("hecate.schema")

local Status = core.enumeration("AccountStatus", { "active", "disabled" })

local Account = core.class("Account", nil, { implements = { schema.Representable } })
function Account.schema()
  return schema.object({
    name = schema.string(),
    status = schema.enumeration(Status),
    tags = schema.array(schema.string()),
  })
end
core.finalise(Account)

local accounts = schema.of(Account)
local _, account = accounts:build({ name = "Ada", status = "active", tags = {} })
-- Not declared by the schema: it never reaches the response.
account.password = "secret"

local plain = accounts:represent(account)
print(plain.status, plain.password, core.is_instance_of(plain, Account))
-- Prints: active	nil	false
print(json.encode(plain.tags), json.encode(plain.name))
-- Prints: []	"Ada"

-- A cycle in the object graph ends with an error that names the limit,
-- instead of a hang.
local Node = core.class("Node", nil, { implements = { schema.Representable } })
function Node.schema() return schema.object({ next = schema.optional(schema.of(Node)) }) end
core.finalise(Node)

local node = core.allocate(Node)
node.next = node
local ok, err = pcall(schema.of(Node).represent, schema.of(Node), node)
print(ok, err.context.violations[1].code)
-- Prints: false	depth_limit
```

La conversion suit le schéma. Un membre d’une énumération de `core` devient son nom. Les parties imbriquées, les
tableaux, les tables associatives, les unions et les unions étiquetées se convertissent récursivement. Un tableau vide
s’encode toujours en `[]` et une table associative vide en `{}`. Un attribut absent est omis, `json.null` reste null, et
une valeur par défaut n’est jamais appliquée. Un attribut qui a été envoyé comme `null` revient comme `null`, si bien que
le contenu fait l’aller-retour. `represent` ne valide pas : il fait confiance à la valeur, car une réponse non conforme
est un bogue du serveur. La seule exception est une union, qui utilise l’alternative qui accepte la valeur et lève une
`ValidationError` quand aucune ne l’accepte. Un cycle lève une `ValidationError` avec le code `depth_limit`.

### Tables associatives et énumérations

Une `map` a des clés chaînes qui ne sont pas connues d’avance et un seul schéma pour toutes les valeurs ;
`min_properties` et `max_properties` en bornent la taille. Elle n’accepte pas de schéma de clé, parce que les clés d’un
objet JSON sont toujours des chaînes.

<!-- example: packages/schema/examples/hecate.schema.map.lua -->
```lua
-- A map has string keys that are not declared in advance, and one schema for
-- every value.
local schema = require("hecate.schema")

local stock = schema.map(schema.integer({ minimum = 0 }), { max_properties = 2 })

print((stock:validate({ apples = 3, pears = 0 })))
-- Prints: true

local _, violations = stock:validate({ apples = -1 })
local violation = assert(violations)[1]
print(violation.path, violation.code)
-- Prints: /apples	minimum

_, violations = stock:validate({ apples = 1, pears = 2, plums = 3 })
violation = assert(violations)[1]
print(violation.path == "", violation.code)
-- Prints: true	max_properties

-- The emission is an object whose `additionalProperties` is the schema of the
-- values.
print(stock:to_json_schema().additionalProperties.type)
-- Prints: integer
```

`schema.enumeration` accepte aussi une [énumération](../../reference/glossary.md#object-model-and-architecture) de
`hecate.core`, un ensemble fermé de valeurs nommées. Sa forme JSON est le nom d’un membre. `validate` et `coerce`
acceptent exactement les noms, jamais un objet membre. `build` remplace un nom par le membre, y compris dans les objets,
les tableaux et les tables associatives. Une valeur par défaut est donnée sous forme de nom.

<!-- example: packages/schema/examples/hecate.schema.enumeration.lua -->
```lua
-- An enumeration of `core` is represented in JSON by the name of its members.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Status = core.enumeration("Status", { "active", "disabled", "pending" })
local account = schema.object({ status = schema.enumeration(Status) })

print((account:validate({ status = "active" })))
-- Prints: true

-- Only the names are accepted, never the member itself.
local _, violations = account:validate({ status = "Active" })
local violation = assert(violations)[1]
print(violation.path, violation.code, table.concat(assert(violation.context).values, " "))
-- Prints: /status	enum	active disabled pending

-- `build` replaces the name by the member.
local _, built = account:build({ status = "disabled" })
print(built.status == Status.disabled)
-- Prints: true

local emitted = account:to_json_schema().properties.status
print(emitted.type, #emitted.enum)
-- Prints: string	3
```

### Types somme : `tagged_union` et `union`

Un [type somme](../../reference/glossary.md#types-and-validation) (*sum type*) est une valeur qui est exactement l’une de
plusieurs variantes. Quand les variantes se distinguent par une propriété qui contient une constante (un champ `type` ou
`kind`), déclarez une `tagged_union` : le validateur lit l’étiquette une fois et ne valide que la variante choisie. Une
violation à l’intérieur de la variante garde son propre chemin. Une étiquette absente est une violation `required` à la
propriété d’étiquette, et une étiquette inconnue ou qui n’est pas une chaîne est une violation `tagged_union` qui liste
les variantes dans `context.values`.

<!-- example: packages/schema/examples/hecate.schema.tagged_union.lua -->
```lua
-- A tagged union reads the tag once and validates only the selected variant.
local schema = require("hecate.schema")

local shape = schema.tagged_union("kind", {
  circle = schema.object({ radius = schema.number({ exclusive_minimum = 0 }) }),
  rectangle = schema.object({ width = schema.number(), height = schema.number() }),
})

print((shape:validate({ kind = "circle", radius = 2 })))
-- Prints: true

-- The violations are those of the selected variant, at the path of the
-- offending value.
local _, violations = shape:validate({ kind = "circle", radius = -1 })
local violation = assert(violations)[1]
print(violation.path, violation.code)
-- Prints: /radius	exclusive_minimum

-- An unknown tag lists the variants; a missing tag is a missing property.
_, violations = shape:validate({ kind = "triangle" })
violation = assert(violations)[1]
print(violation.path, violation.code, table.concat(assert(violation.context).values, " "))
-- Prints: /kind	tagged_union	circle rectangle
_, violations = shape:validate({ radius = 2 })
violation = assert(violations)[1]
print(violation.path, violation.code)
-- Prints: /kind	required

-- The emission is a `oneOf` of the variants, each with the tag as a constant.
print(#shape:to_json_schema().oneOf)
-- Prints: 2
```

Sinon, utilisez `union`. Une union n’accepte jamais null d’elle-même : `nullable` est le seul moyen pour une propriété
d’accepter `json.null`, enveloppez donc l’union, comme `nullable(union(...))`. `schema.union` refuse à la déclaration,
avec une `ArgumentError`, toute alternative qui accepte null (`schema.null()`, un schéma `nullable`,
`schema.literal(json.null)`, une énumération contenant `json.null`), y compris sous `named`, `optional` ou `default`.
`schema.any()` n’est pas refusé : il accepte toute valeur, null compris, par un choix explicite.

<!-- example: packages/schema/examples/hecate.schema.union.lua -->
```lua
-- A union never accepts null on its own: `nullable` is the only way for a
-- property to accept null.
local json = require("hecate.json")
local schema = require("hecate.schema")

local plain = schema.union({ schema.string(), schema.integer() })
print((plain:validate(json.null)))
-- Prints: false

-- A `null` or `nullable` alternative is refused at declaration, with a hint.
local ok, err = pcall(schema.union, { schema.string(), schema.null() })
print(ok, (err --[[@as table]]).code)
-- Prints: false	hecate.core.ArgumentError

-- Wrap the union instead.
local identifier = schema.nullable(plain)
print((identifier:validate(json.null)), (identifier:validate("a1")), (identifier:validate(true)))
-- Prints: true	true	false

-- `any` is different: it accepts every value, null included, by an explicit
-- choice.
print((schema.union({ schema.string(), schema.any() }):validate(json.null)))
-- Prints: true
```

Une `union` décide chaque alternative à tour de rôle, en [mode à échec rapide](../../reference/glossary.md#types-and-validation)
(*fail-fast mode*) : elle s’arrête à la première violation et vérifie d’abord les propriétés littérales, et elle retient
sa réponse pour chaque table du contenu pendant un appel. Le travail est proportionnel aux tables multipliées par les
unions. En garde-fou, un appel qui a besoin de plus de 1 000 000 d’étapes se termine par une violation
`complexity_limit` au chemin où il s’est arrêté. Une `union` en échec rapporte les violations de ses alternatives dans
`context.alternatives`, pour l’union la plus externe seulement.

### Nommer un schéma

Un schéma qui n’a ni classe ni appel à `named` est inséré en ligne dans le contrat et ne reçoit jamais de nom. Pour un
schéma en ligne, `schema.named("User", definition)` est le choix explicite : il valide et convertit comme `definition`,
et l’émission le nomme comme elle nomme une classe. Un nom est fait de lettres, de chiffres, de `_`, de `.` et de `-`.
Deux définitions différentes sous un même nom dans une même émission lèvent une `ArgumentError` qui nomme la collision
et dit d’où vient chaque définition, une classe ou `named` ; des définitions égales partagent une seule définition.

### Voir aussi

- [Encoder et décoder du JSON](../handle-real-traffic/encode-and-decode-json.md) : le codec qu’alimente `represent`.
