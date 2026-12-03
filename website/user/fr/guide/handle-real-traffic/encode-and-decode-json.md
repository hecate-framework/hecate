---
description: Voir où les données changent silencieusement entre un texte JSON et une valeur Lua - grands entiers, flottants entiers, null, listes vides - et comment hecate.json garde chacun intact, comment écrire un texte stable, comment lire la position d’une erreur de décodage et borner une entrée hostile.
order: 4
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Encoder et décoder du JSON

*Mon API lit et écrit du JSON toute la journée. Où les données peuvent-elles changer silencieusement en chemin, et que fait hecate à ce sujet ?*

Chaque corps de requête et chaque réponse de la bibliothèque est du texte JSON
([RFC 8259](https://www.rfc-editor.org/rfc/rfc8259)). Le cadre applicatif le lit et l’écrit pour vous, donc vous appelez rarement
`hecate.json` vous-même. Mais quelques faits à son sujet expliquent des comportements que vous rencontreriez sinon comme des surprises : pourquoi un identifiant ne perd pas ses derniers chiffres, pourquoi un livre sans étiquettes répond `[]` et non `{}`, pourquoi un fichier d’import est refusé à « la ligne 3, colonne 20 ». Cette page les explique avec les données de la bibliothèque. Le code est le projet
`examples/bookshelf-traffic`.

`hecate.json` n’a pas de solution de repli en Lua pur : il a besoin de son module natif. Dans un clone du dépôt, compilez-le une fois avec
`lua tools/run.lua build-native json`.

## Deux mondes qui ne coïncident pas

JSON et Lua se ressemblent, et ne sont pas la même chose. Un texte entre, une valeur Lua en sort, et un texte ressort. Quatre différences peuvent changer les données pendant ce voyage.

```mermaid
flowchart TD
    T["texte JSON"] --> D["décodage"]
    D --> L["valeur Lua"]
    L --> E["encodage"]
    E --> O["texte JSON"]
```

- **Nombres.** JSON n’a qu’une sorte de nombre. Lua 5.5 a des entiers et des flottants. Un client JavaScript, et beaucoup de bibliothèques JSON, transforment tout nombre en flottant 64 bits, qui ne sait pas distinguer `9007199254740992` de `9007199254740993`.
- **`null`.** JSON a un `null`. Lua a `nil`, qui dans une table signifie *la clé est absente*. Un sous-titre absent et un sous-titre à `null` sont deux affirmations différentes, et un PATCH doit pouvoir les distinguer.
- **Listes vides.** `[]` et `{}` sont tous deux une table vide en Lua. Rien dans la table ne dit lequel c’était.
- **Ordre.** Les membres d’un objet JSON n’ont pas d’ordre. Une table Lua non plus, donc le texte que vous écrivez n’a pas d’ordre défini à moins que vous n’en demandiez un.

`hecate.json` garde chacune de ces différences visible au lieu de deviner. Le script `tour/json.lua` montre comment, sur un livre qu’un autre système envoie à la bibliothèque. Lancez-le avec `hecate run tour/json.lua`.

## Décoder un texte

`json.decode(text, options?)` transforme un texte JSON en valeur Lua.

<!-- example: examples/bookshelf-traffic/tour/json.lua -->
```lua
-- What `hecate.json` keeps and what it refuses, on the data of the
-- bookshelf. Run it from the project directory: `hecate run tour/json.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local test = require("hecate.test")
local bookshelf = require("bookshelf")

-- A book as another system sends it: a big identifier, a price with a
-- fraction, a rating that happens to be whole, a missing subtitle and no tags.
local text = [[{"id":9007199254740993,"title":"Dune","price":12.5,]]
  .. [["rating":4.0,"subtitle":null,"tags":[]}]]
local book = json.decode(text)

-- Integers and floats stay apart. The identifier is above 2^53, where a
-- double cannot tell two neighbouring integers apart: it stays an integer.
print(math.type(book.id), math.type(book.price), math.type(book.rating))
-- Prints: integer	float	float
print(("%d"):format(book.id), ("%.0f"):format(book.id + 0.0))
-- Prints: 9007199254740993	9007199254740992

-- The text goes back out as it came in: 4.0 is still a float.
print(json.encode(book, { pretty = true, canonical = true }))
-- Prints: {
--   "id": 9007199254740993,
--   "price": 12.5,
--   "rating": 4.0,
--   "subtitle": null,
--   "tags": [],
--   "title": "Dune"
-- }

-- `null` is a value, not an absence: the key is there and holds `json.null`.
print(book.subtitle == json.null, book.subtitle == nil, rawget(book, "subtitle") ~= nil)
-- Prints: true	false	true

-- `[]` and `{}` are both an empty table in Lua. The decoder marks each one,
-- so that an empty list is written back as a list.
print(json.is_array(book.tags), json.encode(book.tags))
-- Prints: true	[]

-- A table you build has no mark. An empty one is written as an object.
print(json.encode({ title = "Dune", tags = {} }, { canonical = true }))
-- Prints: {"tags":{},"title":"Dune"}
print(json.encode({ title = "Dune", tags = json.array() }, { canonical = true }))
-- Prints: {"tags":[],"title":"Dune"}

-- The same book through the API: the schema represents it, `encode` writes it.
reactor.run(function()
  local client = test.boot(bookshelf.options())
  local bearer = { Authorization = "Bearer s3cret" }
  client:post("/authors", { json = { name = "Frank Herbert" }, fields = bearer })
  local added = client:post("/books", {
    json = { title = "Dune", isbn = "9780441172719", author_id = 1, year = 1965 },
    fields = bearer,
  })
  print(added.status, json.encode(added:read_json(), { pretty = true, canonical = true }))
  -- Prints: 201	{
  --   "author_id": 1,
  --   "id": 1,
  --   "isbn": "9780441172719",
  --   "title": "Dune",
  --   "year": 1965
  -- }
end)

-- A file to import, with a trailing comma on line 3. The error says what,
-- where in bytes, and where in lines and columns.
local file = '[\n  {"title": "Dune"},\n  {"title": "Emma",},\n  {"title": "Persuasion"}\n]'
local ok, err = pcall(json.decode, file)
print(ok, err.context.reason, err.context.offset, err.context.line, err.context.column)
-- Prints: false	syntax	42	3	20
local wrong = file:match("^[^\n]*\n[^\n]*\n([^\n]*)")
print(wrong)
-- Prints:   {"title": "Emma",},
print((" "):rep(err.context.column - 1) .. "^")
-- Prints:                    ^

-- Text that RFC 8259 allows but parsers disagree on is refused: two members
-- of one name, and a number no double can hold.
for _, doubtful in ipairs({ '{"isbn":"1","isbn":"2"}', '{"pages":1e999}' }) do
  local _, refused = pcall(json.decode, doubtful)
  print(doubtful, refused.context.reason)
  -- Prints: {"isbn":"1","isbn":"2"}	duplicate_member_name
  -- {"pages":1e999}	number_out_of_range
end

-- A request body is untrusted: bound its depth and its size.
local deep = ("["):rep(50) .. ("]"):rep(50)
local _, too_deep = pcall(json.decode, deep, { max_depth = 10 })
print(too_deep.context.reason)
-- Prints: depth_limit
local _, too_big = pcall(json.decode, file, { max_size = 20 })
print(too_big.context.reason)
-- Prints: size_limit
```

Lisez les affichages dans l’ordre.

**Les entiers restent des entiers.** Le premier affichage dit `integer float float` : un littéral entier devient un entier Lua, et tout autre nombre devient un flottant. Le deuxième affichage est la raison pour laquelle cela compte. L’identifiant du livre, 9007199254740993, est au-dessus de 2^53, où un flottant ne peut pas distinguer deux entiers voisins. En entier, il est exact. Converti en flottant, il devient `9007199254740992`, un autre livre. Une API qui traiterait les identifiants comme des flottants répondrait avec le mauvais enregistrement sans jamais échouer.

**Les flottants restent des flottants.** La note `4.0` est écrite avec un point, c’est donc un flottant, et le troisième affichage montre que l’encodage la réécrit `4.0`, pas `4`. Un flottant est toujours écrit avec un point ou un exposant, et un entier jamais. Un aller-retour ne change donc rien. (Un schéma de type `integer` refuse `4.0`, parce que c’est un flottant : voir
[Valider les entrées avec des schémas](../make-it-serious/validate-with-schemas.md).)

**`null` est une valeur.** Le quatrième affichage montre que le sous-titre décodé est `json.null`, une valeur à part entière, et que la clé est présente dans la table. `nil` aurait signifié « absent ». La différence est réelle dans une API : sur un PATCH, un sous-titre absent signifie *le laisser* et un sous-titre `null` signifie *l’effacer*. La couche des schémas lit la différence pour vous (`schema.sent`) ; ici vous voyez d’où elle vient.

**Les listes vides gardent leur genre.** Le décodeur marque chaque tableau et chaque objet qu’il fabrique. `json.is_array(value)` et `json.is_object(value)` lisent la marque, et `encode` l’utilise pour réécrire le même texte : `tags` est donc écrit `[]` et jamais `{}`.

**Une table que vous construisez n’a pas de marque.** Les deux affichages qui suivent sont le piège. Un livre que vous construisez avec `tags = {}` s’encode en `"tags":{}`, un objet. Un client qui fait `book.tags.map(...)` plante dessus. Écrivez `json.array()` pour une liste vide et `json.object()` pour un objet vide. (Quand le noyau répond, le schéma de la réponse sait que `tags` est un tableau, et `represent` le marque pour vous : c’est un piège des valeurs construites à la main, pas des réponses.)

Puis les mêmes données par l’API. Le livre ajouté par `POST /books` revient avec son `id`, et `year` est un entier. Notez que les membres de la réponse sont écrits sans ordre défini, le script les trie donc pour les afficher.

## Écrire un texte stable

`json.encode(value, options?)` transforme une valeur Lua en texte JSON compact. Les membres d’un objet sont écrits sans ordre défini. Trois options changent le texte.

- `pretty = true` écrit un membre ou un élément par ligne, indenté de deux espaces. `indent` règle l’indentation (un nombre d’espaces, ou une chaîne d’espaces et de tabulations) et implique `pretty`.
- `canonical = true` ordonne les membres de chaque objet selon les unités de code UTF-16 de leurs noms
  ([RFC 8785](https://www.rfc-editor.org/rfc/rfc8785)), si bien que la même valeur donne toujours le même texte.
- `canonical = "rfc8785"` écrit le schéma de canonisation JSON complet (*JSON Canonicalization Scheme*), pour signer ou hacher : texte compact, chaque nombre
  un double IEEE au format ECMAScript. Un entier au-delà de 2^53 lève une erreur, car le schéma ne peut pas l’écrire exactement.

Pourquoi la bibliothèque voudrait-elle un texte stable ? Pour calculer un `ETag` d’une liste de livres, comparer deux exports, ou écrire un test qui compare des textes : les mêmes données doivent donner les mêmes octets. Les pages du guide de ce site affichent avec `canonical = true` pour la même raison.

<!-- example: packages/json/examples/hecate.json.encode.lua -->
```lua
-- Encoding keeps the difference between integers and floats, writes `json.null`
-- explicitly, and orders members with `canonical` so that the text is stable.
local json = require("hecate.json")

print(json.encode({ b = 1, a = 2.0, c = json.null }, { canonical = true }))
-- Prints: {"a":2.0,"b":1,"c":null}
```

Remarquez que `2.0` reste un flottant, `1` reste un entier, et `null` n’est écrit que parce que la table contient `json.null` :
un `nil` à la fin d’une table ne se voit pas, donc `encode` ne peut pas l’écrire.

## Lire une erreur de décodage

Un texte que `decode` rejette lève une `DecodeError`. Son contexte dit pourquoi, dans `context.reason`, et où, sous forme de `offset`
(en octets), `line` et `column`. Pourquoi la position compte-t-elle ? Parce que le texte est souvent un fichier qu’une personne a écrit, comme l’import d’un catalogue, et « JSON invalide » n’aide en rien dans un fichier de dix mille lignes.

La seconde moitié du script décode un fichier d’import avec une virgule finale à la ligne 3. L’affichage donne la raison, `syntax`, le décalage d’octet 42, la ligne 3 et la colonne 20. Les deux affichages suivants s’en servent pour montrer la ligne et placer un accent circonflexe sous la colonne : il se trouve sous le `}` qui suit la virgule, là où l’analyseur a renoncé. Un éditeur, ou un message d’erreur à l’utilisateur, peut faire de même.

`decode` rejette aussi certains textes que la RFC 8259 permet, car les analyseurs divergent à leur sujet et une divergence est une faille de sécurité (une valeur qu’un analyseur lit et qu’un autre ignore) :

- les noms de membres dupliqués (`duplicate_member_name`) ;
- les demi-codets isolés (*lone surrogates*) ;
- une marque d’ordre des octets ;
- les nombres hors de la plage des doubles (`number_out_of_range`).

Trois raisons ne portent aucune position : `duplicate_member_name` (l’analyseur n’en garde aucune), `size_limit` (le texte entier est
trop long) et `out_of_memory` (une défaillance de ressource, pas un défaut du texte). Le tableau des raisons et ce qu’il faut faire pour
chacune se trouve dans le
[README du paquet](https://github.com/hecate-framework/hecate/blob/main/packages/json/README.md).

<!-- example: packages/json/examples/hecate.json.DecodeError.lua -->
```lua
-- A rejected text raises a `DecodeError` whose context names the reason and the
-- position.
local json = require("hecate.json")

local ok, err = pcall(json.decode, "[1, 2")
print(("%s %s %d %d"):format(ok, err.context.reason, err.context.line, err.context.column))
-- Prints: false syntax 1 6
```

## Borner ce que peut coûter un texte non fiable

Le corps d’une requête vient de n’importe qui. Un texte d’un million de crochets imbriqués, ou d’un gigaoctet, peut épuiser la mémoire ou la pile d’un serveur. Deux options de `decode` le bornent, et les derniers affichages du script les montrent.

- `max_depth` borne l’imbrication des tableaux et des objets, de 1 à 1000 (la valeur par défaut). Vous pouvez l’abaisser, jamais la relever.
- `max_size` borne la longueur du texte, en octets (la valeur par défaut est 16 Mio). Ne la relevez que pour un texte de confiance.

Un texte au-delà d’une borne lève une `DecodeError` avec la raison `depth_limit` ou `size_limit`, avant que le travail ne soit fait.

Dans une application, vous réglez la profondeur de tout JSON que le processus lit et écrit avec la clé de configuration
`limits.max_depth` (voir [Configurer une application](../make-it-serious/configure-an-application.md)). La taille d’un
corps de requête est bornée encore plus tôt, par le `max_content` du serveur (voir [Servir du HTTP](serve-http.md)). Un corps de requête
qui n’est pas du JSON valide n’atteint jamais votre action : le noyau répond `400`.

## Aller plus loin

- [Traiter les formulaires et le multipart](handle-forms-and-multipart.md) : la question suivante. Tout ce qu’envoie un client n’est pas du JSON :
  un formulaire HTML, et un fichier.
- [Diffuser du contenu HTTP](stream-http-content.md) : quand un texte JSON est trop gros pour être tenu en mémoire, l’écrire et le lire une ligne à la
  fois.
- [Valider les entrées avec des schémas](../make-it-serious/validate-with-schemas.md) : `represent` et `build`, qui se placent entre
  le codec JSON et votre code, et `schema.sent` pour PATCH.
- [Répondre aux erreurs avec des détails de problème](../make-it-serious/map-domain-errors-to-problem-details.md) : les réponses sont du JSON
  aussi.
- Référence : [`hecate.json`](../../reference/json/index.md), [`DecodeError`](../../reference/json/DecodeError.md).
