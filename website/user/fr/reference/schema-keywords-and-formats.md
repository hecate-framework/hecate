---
description: Chaque constructeur et chaque option de hecate.schema, le mot-clé de JSON Schema 2020-12 que chacun émet, les valeurs de format prises en charge et les codes de violation.
order: 2
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

<!-- Hand-written reference page (not generated): keep it in step with packages/schema/README.md and
docs/architecture/schemas-and-contracts.md. -->

# Mots-clés et formats de schéma

Cette page liste tout ce que `hecate.schema` accepte : chaque constructeur, ses options, le mot-clé de
[JSON Schema](https://json-schema.org/draft/2020-12) 2020-12 qu’il émet, les valeurs de `format` et les codes des
[violations](glossary.md#types-and-validation). Lisez-la quand vous écrivez un schéma et que vous voulez savoir si une
option existe, comment elle s’écrit, ce que le contrat en dira, ou quel `code` un client recevra.

Elle n’enseigne pas les schémas. Pour cela, lisez
[Valider des valeurs avec des schémas](../guide/make-it-serious/validate-with-schemas.md), qui construit pas à pas les
schémas de l’étagère de livres, et [Schémas et contrats](../guide/discover/schemas-and-contracts.md), qui explique
pourquoi un schéma est une valeur du programme. Les signatures sont dans la référence générée de
[`hecate.schema`](schema/index.md).

Les options suivent le vocabulaire de JSON Schema en `snake_case` ([glossaire](glossary.md#types-and-validation)). Une
option inconnue, une option du mauvais type ou un intervalle incohérent (`minimum` au-dessus de `maximum`) lève
`hecate.core.ArgumentError` à la déclaration, avec la liste des options acceptées.

## Les constructeurs en un coup d’œil

```mermaid
flowchart TD
    S["schema"] --> B["Types de base<br/>string, integer, number,<br/>boolean, null, any"]
    S --> K["Constantes<br/>literal, enumeration"]
    S --> C["Conteneurs<br/>object, map, array"]
    S --> U["Types somme<br/>union, tagged_union"]
    S --> N["Noms et classes<br/>named, of"]
    C --> W["Enveloppes de propriété<br/>optional, nullable, default"]
```

Chaque case est une section ci-dessous. Un schéma se construit en composant ces constructeurs : un `object` contient des
schémas, et une enveloppe décore une propriété d’un objet.

## Une déclaration, un document

Cet exemple déclare un livre et affiche le JSON Schema qu’il émet. Lisez-le à côté des sections ci-dessous : `optional`
laisse `year` hors de `required`, `enumeration` devient `enum`, et les options deviennent `minLength`, `maxLength`,
`minimum` et `maxItems`.

<!-- example: packages/schema/examples/hecate.schema.emission.lua -->
```lua
-- One declaration, and the JSON Schema document it emits. Each constructor of
-- the reference maps to a keyword: optional leaves a property out of
-- `required`, `enumeration` becomes `enum`, `array` takes `maxItems`.
local json = require("hecate.json")
local schema = require("hecate.schema")

local book = schema.object({
  title = schema.string({ min_length = 1, max_length = 200 }),
  year = schema.optional(schema.integer({ minimum = 1450 })),
  genre = schema.enumeration({ "novel", "essay" }),
  tags = schema.array(schema.string(), { max_items = 5 }),
})

print(json.encode(book:to_json_schema(), { pretty = true, canonical = true }))
-- Prints: {
--   "$schema": "https://json-schema.org/draft/2020-12/schema",
--   "additionalProperties": false,
--   "properties": {
--     "genre": {
--       "enum": [
--         "novel",
--         "essay"
--       ]
--     },
--     "tags": {
--       "items": {
--         "type": "string"
--       },
--       "maxItems": 5,
--       "type": "array"
--     },
--     "title": {
--       "maxLength": 200,
--       "minLength": 1,
--       "type": "string"
--     },
--     "year": {
--       "minimum": 1450,
--       "type": "integer"
--     }
--   },
--   "required": [
--     "genre",
--     "tags",
--     "title"
--   ],
--   "type": "object"
-- }
```

Remarquez que `required` liste `genre`, `tags` et `title` et non `year`, que `additionalProperties` vaut `false` par
défaut, et que les clés sortent dans l’ordre alphabétique : l’encodage est canonique, si bien que le même schéma émet
toujours le même texte.

## Types de base

- `schema.string(options?)` accepte une chaîne Lua et émet `type: string`.
- `schema.integer(options?)` accepte un entier Lua (`1.0` et `1.5` sont refusés) et émet `type: integer`.
- `schema.number(options?)` accepte n’importe quel nombre Lua et émet `type: number`.
- `schema.boolean()` accepte `true` et `false` et émet `type: boolean`.
- `schema.null()` n’accepte que `json.null` et émet `type: null`.
- `schema.any()` accepte toute valeur, `json.null` compris, et émet `{}` (aucune contrainte).

## Options des chaînes

| Option | Type | Émet | Code de violation |
|---|---|---|---|
| `min_length` | entier | `minLength` | `min_length` |
| `max_length` | entier | `maxLength` | `max_length` |
| `pattern` | motif Lua | `pattern`, traduit en ECMA-262 | `pattern` |
| `format` | l’un des formats ci-dessous | `format` | `format` |
| `logger` | objet avec `warning(message, fields)` | rien | aucun |

- Les longueurs comptent des caractères UTF-8. Une chaîne qui n’est pas de l’UTF-8 valide reçoit la violation
  `invalid_utf8` quand une longueur est déclarée.
- `pattern` est un motif Lua, pas une expression régulière. Ancrez-le (`^...$`) et déclarez `max_length` : un motif Lua
  peut faire du retour arrière. L’émission traduit exactement un sous-ensemble et refuse `%b`, `%f`, la capture de
  position `()` et les octets non ASCII, avec une `ArgumentError` à l’émission. Un motif mal formé (`ab%`, `(a`, `[a`)
  est refusé à la déclaration.
- `logger` reçoit, à la déclaration, un avertissement pour un motif qui ne peut pas être émis. Sans lui, c’est le
  journaliseur par défaut de `hecate.log` qui le reçoit, lorsque ce module est chargé.
- `pattern` et `format` ne sont pas vérifiés sur une chaîne qui a déjà une violation `invalid_utf8` ou `max_length`.
  Sans `max_length`, une chaîne de plus de 65 536 octets n’est pas confrontée au motif : elle reçoit une violation
  `pattern` (ou `format`) avec `context.reason = "too_long_for_pattern"`.

## Formats

`format` accepte ces valeurs. Toute autre valeur est refusée à la déclaration, avec la liste des formats acceptés. Les
vérifications sont des sous-ensembles prudents des normes.

- `uuid` accepte 8-4-4-4-12 chiffres hexadécimaux séparés par des traits d’union, en majuscules ou en minuscules
  (RFC 9562, forme textuelle).
- `date` accepte `YYYY-MM-DD`, une vraie date du calendrier, années bissextiles comprises (`full-date` de la RFC 3339).
- `date-time` accepte une `date`, `T` ou `t`, `hh:mm:ss`, une fraction facultative, puis `Z`, `z` ou
  `+hh:mm`/`-hh:mm`. Une seconde égale à 60 est acceptée (`date-time` de la RFC 3339).
- `email` accepte un seul `@`, une partie locale non vide et un domaine à points sans étiquette vide. Aucune espace ni
  aucun caractère de contrôle n’est permis, et le texte fait au plus 254 octets (RFC 5321, longueur).
- `ipv4` accepte quatre nombres séparés par des points, chacun de 0 à 255, sans zéro initial (RFC 2673, section 3.2).
- `uri` accepte un schéma suivi de `:` et seulement des caractères non réservés, réservés et encodés par pourcentage
  (RFC 3986).

Les autres formats de JSON Schema (`hostname`, `ipv6`, `time`, `uri-reference`, ...) ne sont pas pris en charge.

## Options des nombres

`schema.integer` et `schema.number` prennent les mêmes options.

| Option | Type | Émet | Code de violation |
|---|---|---|---|
| `minimum` | nombre | `minimum` | `minimum` |
| `maximum` | nombre | `maximum` | `maximum` |
| `exclusive_minimum` | nombre | `exclusiveMinimum` | `exclusive_minimum` |
| `exclusive_maximum` | nombre | `exclusiveMaximum` | `exclusive_maximum` |
| `multiple_of` | nombre entier supérieur à 0 | `multipleOf` | `multiple_of` |

`multiple_of` refuse un diviseur fractionnaire tel que `0.01` : utilisez des entiers en
[unités mineures](glossary.md#types-and-validation), ou une `string` avec un `pattern` pour un nombre fixe de décimales.

## Constantes

- `schema.literal(value)` accepte exactement `value`, émet `const` et signale le code `literal`.
- `schema.enumeration({ "a", "b" })` accepte l’une des constantes, émet `enum` et signale le code `enum`.
- `schema.enumeration(core_enumeration)` accepte le nom d’un membre d’une énumération de `hecate.core`, et `build`
  donne le membre. Il émet `type: string` et `enum`, et signale le code `enum`.

## Objets et dictionnaires

- `schema.object(properties, options?)` a l’option `additional_properties` (booléen, `false` par défaut). Il émet
  `type: object`, `properties`, `required` et `additionalProperties`.
- `schema.map(value, options?)` a les options `min_properties` et `max_properties` (entiers). Il émet `type: object`,
  `additionalProperties: <value>`, `minProperties` et `maxProperties`.

Chaque propriété d’un `object` est obligatoire, sauf si elle est enveloppée (section suivante). Une propriété non
déclarée est la violation `additional_properties` ; une propriété manquante est `required`. Un `map` a des clés de type
chaîne qui ne sont pas déclarées à l’avance, toutes avec le schéma `value`. Il n’y a pas de schéma de clé.

### Enveloppes de propriété

- `schema.optional(inner)` : la propriété peut être absente. Elle émet le schéma de `inner`, et la propriété n’est pas
  dans `required`.
- `schema.nullable(inner)` : la valeur peut aussi être `json.null`. Elle émet `anyOf: [<inner>, { type: null }]`.
- `schema.default(inner, value)` : quand la propriété est absente, `coerce` et `build` (pas PATCH) fournissent une copie
  de `value`. Elle émet le schéma de `inner` avec `default`.

## Tableaux

`schema.array(item, options?)` :

| Option | Type | Émet | Code de violation |
|---|---|---|---|
| `min_items` | entier | `minItems` | `min_items` |
| `max_items` | entier | `maxItems` | `max_items` |
| `unique_items` | booléen | `uniqueItems` | `unique_items` |
| `delimiter` | chaîne non vide, `","` par défaut | rien | aucun |

`delimiter` est la façon dont `coerce` découpe un texte (un paramètre de requête, par exemple) en éléments. Les JSON
Pointers des éléments sont numérotés à partir de 0.

## Types somme

- `schema.union(alternatives)` accepte une valeur qu’au moins une alternative accepte
  ([type somme](glossary.md#types-and-validation)). Il émet `anyOf`.
- `schema.tagged_union(tag, variants)` prend `variants`, un dictionnaire d’un nom vers un schéma `object`, et la
  propriété `tag` contient le nom. Il émet `oneOf`, chaque variante avec son étiquette en `const`.

Une `union` refuse à la déclaration toute alternative qui accepte null, sauf `schema.any()` : écrivez
`schema.nullable(schema.union(...))`. Préférez `tagged_union` pour des objets qui diffèrent par une étiquette : elle
aiguille sur l’étiquette et coûte moins cher.

## Noms et classes

- `schema.of(Class)` est le schéma d’une classe qui implémente `schema.Representable`
  ([schéma lié à une classe](glossary.md#types-and-validation)). Il émet un `$ref` vers `$defs/<class name>`.
- `schema.named(name, inner)` est un schéma en ligne auquel on donne un nom. Il émet un `$ref` vers `$defs/<name>`.

Deux corps différents sous un même nom dans une même émission lèvent `ArgumentError`.

## Mots-clés jamais émis

L’émission couvre `type`, `enum`, `const`, les mots-clés numériques, de chaîne, de tableau et d’objet ci-dessus,
`properties`, `required`, `additionalProperties`, `items`, `anyOf`, `oneOf`, `default`, `format`, `$defs` et le `$ref`
local. Ces mots-clés de JSON Schema n’ont pas de constructeur : `allOf`, `not`, `if`, `then`, `else`, `contains`,
`prefixItems`, `patternProperties`, `propertyNames`, `dependentSchemas`, `dependentRequired`,
`unevaluatedProperties`, `unevaluatedItems`, `$id`, les ancres, `$dynamicRef`, le `$ref` distant et les mots-clés
`content`.

Un prédicat écrit en Lua (`refine`) n’est pas proposé : JSON Schema ne pourrait pas l’exprimer, et le contrat émis serait
plus lâche que la vérification.

## Codes de violation {#violation-codes}

Chaque [violation](glossary.md#types-and-validation) a un `path` (JSON Pointer, RFC 6901), un `code`, un `message` et un
`context`. Les codes sont stables. Un client les lit dans les `errors` d’une réponse `422` ;
[Valider des valeurs avec des schémas](../guide/make-it-serious/validate-with-schemas.md) en montre une.

| Code | Champs de contexte | Levé par |
|---|---|---|
| `type` | `expected`, `received` | chaque sorte, pour une valeur d’un autre type |
| `required` | `property` | `object` ; `tagged_union` sans son étiquette |
| `additional_properties` | `property` | `object` |
| `minimum`, `maximum` | `minimum`, `maximum` | `integer`, `number` |
| `exclusive_minimum`, `exclusive_maximum` | `exclusive_minimum`, `exclusive_maximum` | `integer`, `number` |
| `multiple_of` | `multiple_of` | `integer`, `number` |
| `min_length`, `max_length` | `min_length`, `max_length` | `string` |
| `invalid_utf8` | aucun | `string` avec une longueur déclarée |
| `pattern` | `pattern`, et `reason`, `max_bytes` | `string` |
| `format` | `format`, et `reason`, `max_bytes` | `string` |
| `literal` | `value` | `literal` |
| `enum` | `values` | `enumeration` |
| `min_items`, `max_items` | `min_items`, `max_items` | `array` |
| `unique_items` | `index` | `array` |
| `min_properties`, `max_properties` | `min_properties`, `max_properties` | `map` |
| `union` | `alternatives` | `union` |
| `tagged_union` | `tag`, `values` | `tagged_union`, pour une étiquette inconnue |
| `coercion` | `expected` | `coerce`, et `build` avec `coerce = true` |
| `depth_limit` | `max_depth` | chaque conteneur, au-delà de 1000 niveaux, ou au-delà de `limits.max_depth` quand il est plus bas |
| `complexity_limit` | `max_steps` | un appel qui dépense plus de 1 000 000 d’étapes |
| `too_many_violations` | `max` | un appel qui conserve 100 violations ; elle remplace la 101e |

`context.reason` de `pattern` et de `format` vaut `too_long_for_pattern`, ou `malformed_pattern` pour un `pattern`
auquel Lua a renoncé.

## Pour aller plus loin

- [Valider des valeurs avec des schémas](../guide/make-it-serious/validate-with-schemas.md) : comment utiliser ces
  constructeurs sur l’étagère de livres, et ce que le client lit quand une règle est rompue.
- [Faire correspondre les erreurs du domaine à des détails de problème](../guide/make-it-serious/map-domain-errors-to-problem-details.md) :
  comment une violation devient une réponse `422`.
- [Schémas et contrats](../guide/discover/schemas-and-contracts.md) : pourquoi un schéma est une valeur d’exécution, et
  les limites de la traduction vers JSON Schema.
- [Codes d’erreur](error-codes.md) : les classes d’erreur, par opposition aux codes de violation de cette page.
- La référence générée de [`hecate.schema`](schema/index.md) : la signature de chaque fonction.
