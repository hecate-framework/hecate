---
description: Déclarer des schémas avec hecate.schema, valider et convertir des valeurs avec des chemins d’erreur JSON Pointer, construire des instances de vos classes et émettre du JSON Schema 2020-12.
order: 2
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Valider des valeurs avec des schémas

Ce guide montre comment déclarer un [schéma](../../reference/glossary.md#types-and-validation) (*schema*) avec
`hecate.schema`, et quoi en faire. Un schéma est la déclaration d’un type : une seule valeur qui valide, convertit et
décrit les données de votre API. Le guide est.

Il couvre, dans l’ordre :

- valider une valeur et rapporter ce qui ne va pas ;
- donner son schéma à une classe, et construire des instances de cette classe ;
- représenter une instance dans une réponse ;
- émettre le document JSON Schema 2020-12 correspondant ;
- les constructions qui demandent de l’attention : chaînes, nombres, tables associatives, énumérations, unions et noms.

Pour comprendre pourquoi les schémas fonctionnent ainsi, lisez [Schémas et contrats](../discover/schemas-and-contracts.md).
Chaque constructeur, option et code de violation est listé dans
[Mots-clés et formats de schéma](../../reference/schema-keywords-and-formats.md).

## Déclarer et valider

Un schéma est une valeur immuable. Vous le construisez à partir de constructeurs comme `string`, `integer`, `object`,
`array`, `optional` et `union`. Leurs options sont des raffinements : `integer` avec `minimum = 0` est un
[type raffiné](../../reference/glossary.md#types-and-validation) (*refinement type*), un type de base restreint par un
prédicat.

`validate` vérifie une valeur par rapport au schéma et collecte chaque
[violation](../../reference/glossary.md#types-and-validation) (*violation*), une raison pour laquelle la valeur n’est pas
conforme. Le `path` de chaque violation est un JSON Pointer de la RFC 6901 vers la valeur fautive.

<!-- example: packages/schema/examples/hecate.schema.validate.lua -->
```lua
-- Declare a schema once, then validate a value: every violation is collected,
-- each with the JSON Pointer of the offending value.
local schema = require("hecate.schema")

local user = schema.object({
  name = schema.string({ min_length = 1 }),
  age = schema.integer({ minimum = 0 }),
})

local ok, violations = user:validate({ name = "", age = -1 })
assert(violations)
print(("%s %d %s %s"):format(tostring(ok), #violations, violations[1].path, violations[2].path))
-- Prints: false 2 /age /name
```

Un `object` rejette les propriétés qu’il ne déclare pas, avec la violation `additional_properties`. L’option
`additional_properties = true` les accepte au contraire. Les codes de violation sont stables ; la liste est dans
[Mots-clés et formats de schéma](../../reference/schema-keywords-and-formats.md#violation-codes).

`check(value)` est la forme qui lève de `validate`. Elle renvoie la valeur quand la valeur est conforme. Sinon elle lève
une `ValidationError` dont `context.violations` contient la même liste.

`coerce` et `build`, montrées plus bas, ne lèvent pas d’erreur. Elles renvoient deux valeurs : `true` et le résultat, ou
`false` et la liste des violations.

### Rapporter les violations à un client

Un client qui a envoyé une valeur fausse a besoin de savoir quoi corriger : le JSON Pointer de chaque valeur fautive, un
code stable et un message. Une erreur Lua ne lui dit rien.

`check` lève une `ValidationError`. Son `context.violations` devient les `errors` d’une réponse de
[détails de problème](../../reference/glossary.md#http) (*problem details*, RFC 9457), une entrée par violation. L’exemple
construit le `422` que le noyau (*kernel*) renvoie pour les entrées d’une requête :

<!-- example: packages/schema/examples/hecate.schema.Schema.check.lua -->
```lua
-- Report violations to a client: `check` raises a `ValidationError`, and its
-- violations become the `errors` of a problem details response (RFC 9457).
-- The kernel builds this 422 for you from the inputs of a request.
local core = require("hecate.core")
local schema = require("hecate.schema")

local user = schema.object({
  name = schema.string({ min_length = 1 }),
  age = schema.integer({ minimum = 0 }),
})

local ok, err = pcall(user.check, user, { name = "", age = -1 })
print(ok, core.is_instance_of(err, core.ValidationError))
-- Prints: false	true

-- The 422 of the kernel: one entry per violation, with the JSON Pointer of the
-- value and the stable code (the kernel adds the `source` of an input).
local problem = {
  type = "about:blank",
  title = "Unprocessable Content",
  status = 422,
  detail = "The request content does not conform to the contract.",
  errors = {},
}
for _, violation in ipairs(err.context.violations) do
  local entry = { pointer = violation.path, code = violation.code }
  problem.errors[#problem.errors + 1] = entry
end
for _, entry in ipairs(problem.errors) do
  print(entry.pointer, entry.code)
end
-- Prints: /age	minimum
-- /name	min_length

-- Each violation also has a message, with no client value in it. The kernel
-- adds it to the entries only when `errors.expose_details` is true.
print(err.context.violations[1].message)
-- Prints: the value is less than 0

-- A conforming value is returned as it is.
print(user:check({ name = "Ada", age = 36 }).name)
-- Prints: Ada
```

Le noyau fait cette conversion pour vous quand il lit les entrées d’une requête. Chaque entrée porte aussi la `source`
de l’entrée (`path`, `query`, `header`, `cookie` ou `content`). Le `message` d’une violation ne contient jamais la valeur
envoyée par le client ; le noyau ne l’ajoute pourtant que si `errors.expose_details` vaut `true`. Une `ValidationError`
levée par votre propre code, par `check` dans une action par exemple, répond `500` à la place. Voir
[Faire correspondre les erreurs du domaine à des détails de problème](map-domain-errors-to-problem-details.md#know-what-the-guard-does).

## Donner son schéma à une classe

Une classe de votre application peut posséder le schéma de ses instances. Ce schéma est alors un
[schéma lié à une classe](../../reference/glossary.md#types-and-validation) (*class-bound schema*) : la classe possède son
nom, et `build` fabrique des instances de la classe.

Pour lier un schéma à une classe :

1. Déclarez l’[interface](../../reference/glossary.md#object-model-and-architecture) `schema.Representable` dans les
   options de la classe. Elle exige une fonction de niveau classe `schema`.
2. Écrivez cette fonction de niveau classe `schema()`, qui renvoie le schéma.
3. Utilisez `schema.of(Class)` partout où la classe est une partie d’un autre schéma.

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

L’interface rend la règle vérifiable. `finalise` lève une `ConformanceError` pour une classe qui déclare
`schema.Representable` sans fonction `schema`.

La déclarer est obligatoire. `schema.of` refuse une classe qui ne la déclare pas, même si la classe a `schema()`, avec
une `ArgumentError` qui nomme la classe et l’interface. Le refus a lieu à la déclaration pour une classe déjà finalisée,
sinon au premier emploi.

L’émission place la définition une seule fois dans le `$defs` racine, sous le nom de la classe, et utilise un `$ref` à
chaque emploi. Les classes peuvent se référencer mutuellement ou elles-mêmes.

## Construire des instances

[`build`](../../reference/glossary.md#types-and-validation) valide un contenu JSON décodé, puis fabrique l’instance de
chaque partie liée à une classe. Appelez-la sous la forme `build(content, { method })`. Elle renvoie `true` et la
valeur, ou `false` et les violations.

Ce que fait `build` :

- Une partie déclarée avec `schema.of(Class)` devient une instance de sa classe, dans les propriétés, les tableaux, les
  tables associatives et les unions.
- L’`init` de la classe n’est pas appelé.
- Un attribut absent, ou un `null` explicite, vaut `nil` dans l’instance.
- Quand une classe est une `value_class`, ses instances sont construites figées.

`method` vaut `"POST"` ou `"PUT"` (strict, par défaut) ou `"PATCH"`. La règle d’un PATCH est dans les sections
suivantes.

### Construire à partir de textes de chemin, de requête et de champs d’en-tête

Les valeurs de requête, de chemin et de champs d’en-tête sont des textes. La
[coercition](../../reference/glossary.md#types-and-validation) (*coercion*), la conversion d’un texte en valeur typée, est
le travail de `coerce`. `validate` ne convertit jamais :

```lua
local schema = require("hecate.schema")

local page = schema.integer({ minimum = 1 })
print(page:coerce("3"))
-- Prints: true	3
print((page:validate("3")))
-- Prints: false
```

Passez `coerce = true` à `build` pour convertir les textes avec les règles de `coerce` et construire les instances en un
seul appel :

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

- Un texte qui ne peut pas être converti donne la même violation `coercion`, au même chemin, que `coerce`.
- Les valeurs par défaut s’appliquent une seule fois, dans la conversion, et jamais pour un PATCH.
- `schema.sent` n’enregistre que les attributs fournis par le client.
- `coerce` doit être un booléen ; toute autre valeur lève une `ArgumentError`.

### Remplir les propriétés absentes avec des valeurs par défaut

`schema.default(inner, value)` rend une propriété facultative et lui donne une valeur quand elle est absente. `coerce`
(textes) et `build` (contenu JSON) donnent à une propriété absente une copie profonde neuve de la valeur par défaut.

<!-- example: packages/schema/examples/hecate.schema.default.lua -->
```lua
-- A default makes a property optional. A POST or PUT receives a fresh copy of
-- it; a PATCH never does, because an absent attribute of a PATCH means
-- unchanged.
local core = require("hecate.core")
local schema = require("hecate.schema")

local Article = core.class("Article", nil, { implements = { schema.Representable } })
function Article.schema()
  return schema.object({
    title = schema.string(),
    tags = schema.default(schema.array(schema.string()), { "draft" }),
  })
end
core.finalise(Article)

local articles = schema.of(Article)

local _, created = articles:build({ title = "Hello" })
print(#created.tags, created.tags[1], schema.sent(created, "tags"))
-- Prints: 1	draft	false

-- The default is copied: changing it on one instance changes nothing else.
created.tags[1] = "changed"
local _, other = articles:build({ title = "Again" })
print(other.tags[1])
-- Prints: draft

local _, patched = articles:build({ title = "Renamed" }, { method = "PATCH" })
print(patched.tags, schema.sent(patched, "tags"))
-- Prints: nil	false

-- `validate` never supplies a value; it only checks.
print((schema.object({ tags = schema.default(schema.string(), "x") }):validate({})))
-- Prints: true
```

Comme la valeur par défaut est copiée, aucune table n’est partagée entre des requêtes, et le contenu que vous avez passé
n’est jamais modifié.

La valeur par défaut doit se conformer à `inner` ; cela est vérifié à la déclaration. Un `null` explicite reste `null` et
ne prend jamais la valeur par défaut. `validate` ne fournit jamais de valeur.

### Distinguer inchangé et effacé dans un PATCH

Dans un PATCH, un attribut absent signifie inchangé et un `null` explicite signifie effacé. Les deux laissent
l’attribut à `nil` dans l’instance. L’[ensemble de présence](../../reference/glossary.md#types-and-validation)
(*presence set*), les noms des attributs qui étaient dans le contenu, les distingue : lisez-le avec
`schema.sent(instance, name)`.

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

`schema.sent` vaut vrai quand l’attribut était dans le contenu, `null` compris. Elle vaut faux pour un attribut rempli
par une valeur par défaut.

Un PATCH n’assouplit que les propriétés requises de l’objet de premier niveau. Les objets imbriqués restent stricts, et
un `null` échoue sauf si la propriété est `nullable`.

Une valeur que `build` n’a pas faite n’a rien envoyé : `sent` renvoie faux sans lever d’erreur.

## Représenter une instance dans une réponse

[`represent`](../../reference/glossary.md#types-and-validation) est l’autre sens de `build`. Elle transforme une instance
en valeurs simples que `json.encode` peut écrire : sa [représentation](../../reference/glossary.md#types-and-validation)
(*representation*). `hecate.json` ne sait rien des classes : c’est donc le schéma qui fait la conversion.

Une partie liée à une classe devient une table simple des attributs que son schéma déclare, et seulement ceux-là. Un
attribut que le schéma ne déclare pas, comme un `password`, n’apparaît jamais, même si l’instance l’a.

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

La conversion suit le schéma :

- Un membre d’une énumération de `core` devient son nom.
- Les parties imbriquées, les tableaux, les tables associatives, les unions et les unions étiquetées se convertissent
  récursivement.
- Un tableau vide s’encode toujours en `[]`, et une table associative vide en `{}`.
- Un attribut absent est omis, `json.null` reste null, et une valeur par défaut n’est jamais appliquée.
- Un attribut qui a été envoyé comme `null` (une instance faite par `build`) revient comme `null` : le contenu fait donc
  l’aller-retour.
- Une méthode ou un champ de prototype de la classe n’apparaît jamais.

`represent` ne valide pas : elle fait confiance à la valeur, parce qu’une réponse non conforme est un bogue du serveur.
Appelez `validate` là où vous voulez la vérifier. La seule exception est une union : elle utilise l’alternative qui
accepte la valeur, et lève `ValidationError` quand aucune ne l’accepte.

L’entrée n’est pas modifiée, et le résultat ne partage aucune table avec elle.

La garde d’imbrication et le [budget de travail](../../reference/glossary.md#types-and-validation) (*work budget*)
s’appliquent comme pour `validate`. Un cycle dans le graphe d’objets lève une `ValidationError` dont la violation a le
code `depth_limit` et le JSON Pointer où elle s’est arrêtée.

## Émettre du JSON Schema

`to_json_schema()` renvoie un document JSON Schema 2020-12 sous forme de valeurs simples.

<!-- example: packages/schema/examples/hecate.schema.to_json_schema.lua -->
```lua
-- The same schema emits a JSON Schema 2020-12 document, here to list its
-- required properties.
local schema = require("hecate.schema")

local user = schema.object({
  name = schema.string(),
  nickname = schema.optional(schema.string()),
})

local document = user:to_json_schema()
print(("%s %d"):format(document.type, #document.required))
-- Prints: object 1
```

Les choix faits de façon conservatrice (par exemple, `integer` refuse `1.0`) sont énumérés dans le README du paquet et
dans les questions ouvertes.

## Contraindre les chaînes

`format` vérifie un format courant : `uuid`, `date`, `date-time`, `email`, `ipv4` ou `uri`.

`pattern` est un motif Lua, pas une expression régulière. La validation l’utilise tel qu’il est écrit. L’émission le
traduit en expression régulière ECMA-262 pour le contrat.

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

Les motifs Lua peuvent revenir en arrière (*backtrack*) : ancrez-les donc avec `^` et `$` et déclarez `max_length`.
Sans `max_length`, une chaîne de plus de 65536 octets n’est pas appariée : elle reçoit une violation `pattern` avec
`context.reason` valant `too_long_for_pattern`. Un motif mal formé comme `ab%` est refusé quand vous le déclarez.

La traduction est exacte pour un sous-ensemble défini et refuse le reste. Parmi les constructions refusées figurent `%b`,
`%f`, la capture de position `()`, tout octet non ASCII dans le motif et une classe complémentée dans un ensemble
(`[%W]`). Le sous-ensemble est décrit dans
[la spécification](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/schemas-and-contracts.md#the-pattern-option).

Un schéma qui a un tel motif valide quand même en Lua. Mais `to_json_schema()` lève une `ArgumentError` qui le dit et
indique comment réécrire le motif : utilisez des ensembles, des classes, `format`, `min_length` ou `enum`.

Pour être prévenu à la déclaration, passez un `logger` : tout objet doté d’une méthode `warning(message, fields)`. Le
texte de l’avertissement contient le motif et la raison, et `fields` aussi.

## Limiter les nombres et les décimales

`integer` n’accepte que des entiers Lua : `1.0` est donc refusé.

`multiple_of` prend un diviseur entier strictement positif. Un diviseur fractionnaire comme `0.01` est refusé à la
déclaration, parce que les flottants binaires ne savent pas exprimer un pas décimal. `19.99` serait rejeté pour `0.01`,
alors qu’un validateur à arithmétique décimale l’accepte : le contrat et le validateur ne seraient pas d’accord.

Pour limiter le nombre de décimales, choisissez l’une de ces deux solutions :

- Utilisez un entier en [unités mineures](../../reference/glossary.md#types-and-validation) (*minor units*), par exemple
  des centimes, ce qui est le bon modèle pour l’argent.
- Utilisez une chaîne avec un `pattern`, par exemple exactement deux décimales. JSON Schema n’a pas d’autre mot-clé pour
  un nombre de décimales.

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

## Déclarer une table associative

Un `map` a des clés de type chaîne qui ne sont pas connues à l’avance, et un seul schéma pour toutes les valeurs.
`min_properties` et `max_properties` bornent sa taille.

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

Un `map` ne prend pas de schéma de clés, parce que les clés d’un objet JSON sont toujours des chaînes.

## Utiliser une énumération de `hecate.core`

`schema.enumeration` accepte aussi une [énumération](../../reference/glossary.md#object-model-and-architecture) de
`hecate.core`, un ensemble fermé de valeurs nommées. La forme JSON d’un membre est son nom.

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

- `validate` et `coerce` acceptent exactement les noms, et jamais un objet membre.
- `build` remplace un nom par le membre, y compris dans les objets, les tableaux et les tables associatives.
- Une valeur par défaut se donne sous forme de nom.

## Choisir entre `union` et `tagged_union`

Un [type somme](../../reference/glossary.md#types-and-validation) (*sum type*) est une valeur qui est exactement l’une de
plusieurs variantes. `hecate.schema` a deux constructeurs pour cela : `union` et `tagged_union`.

Quand les alternatives se distinguent par une propriété qui contient une constante (un champ `type` ou `kind`),
déclarez une `tagged_union`. Le validateur lit l’étiquette une fois et ne valide que la variante choisie, sans
revalidation.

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

- Une violation à l’intérieur de la variante garde son propre chemin.
- Une étiquette absente est une violation `required` à la propriété d’étiquette.
- Une étiquette inconnue ou qui n’est pas une chaîne est une violation `tagged_union` qui énumère les variantes dans
  `context.values`.

### Faire accepter null à une union

Une union n’accepte jamais null d’elle-même : `nullable` est le seul moyen pour une propriété d’accepter `json.null`.
Enveloppez plutôt l’union, sous la forme `nullable(union(...))`.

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

`schema.union` refuse à la déclaration, avec une `ArgumentError`, toute alternative qui accepte null :

- `schema.null()` ;
- un schéma `nullable` ;
- `schema.literal(json.null)` ;
- une énumération contenant `json.null`.

Le refus s’applique aussi sous `named`, `optional` ou `default`.

`schema.any()` n’est pas refusé. Il accepte toutes les valeurs, null compris, par un choix explicite et différent.

### Connaître le coût d’une union

Une `union` décide chaque alternative à tour de rôle, en [mode à échec rapide](../../reference/glossary.md#types-and-validation)
(*fail-fast mode*) : elle s’arrête à la première violation, et vérifie d’abord les propriétés littérales. Elle mémorise
sa réponse pour chaque table du contenu pendant un appel. Le travail est donc proportionnel au nombre de tables
multiplié par le nombre d’unions.

En dernier recours, un appel qui demande plus de 1 000 000 d’étapes se termine par une violation `complexity_limit` au
chemin où il s’est arrêté.

Une `union` en échec ne rapporte les violations de ses alternatives dans `context.alternatives` que pour l’union la plus
externe.

## Nommer un schéma sans classe

Un schéma qui n’a ni classe ni appel à `named` est mis en ligne (*inlined*) et ne reçoit jamais de nom.

Pour un schéma en ligne qui n’a pas de classe, `schema.named("User", definition)` est le choix explicite. Il valide et
convertit comme `definition`, et l’émission le nomme de la même façon qu’une classe. Un nom est composé de lettres, de
chiffres, de `_`, de `.` et de `-`.

Deux définitions différentes sous un même nom dans une même émission lèvent une `ArgumentError`. L’erreur nomme le nom
en conflit et dit d’où vient chaque définition : une classe ou `named`. Cela couvre un nom en ligne égal au nom d’une
classe. Des définitions égales partagent une seule définition.

## Voir aussi

- [Schémas et contrats](../discover/schemas-and-contracts.md) : pourquoi les schémas fonctionnent ainsi, et leurs
  limites.
- [Mots-clés et formats de schéma](../../reference/schema-keywords-and-formats.md) : chaque constructeur, option et code.
- [Faire correspondre les erreurs du domaine à des détails de problème](map-domain-errors-to-problem-details.md) :
  comment le noyau répond aux violations.
- [Encoder et décoder du JSON](../handle-real-traffic/encode-and-decode-json.md) : le codec que `represent` alimente.
