---
description: Chaque constructeur et option de hecate.schema, le mot-clé JSON Schema 2020-12 que chacun émet, les valeurs de format prises en charge et les codes de violation.
order: 2
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

<!-- Page de référence rédigée à la main (non générée) : à tenir synchrone avec packages/schema/README.md et
docs/architecture/schemas-and-contracts.md. -->

# Mots-clés et formats de schéma

Cette page liste ce que `hecate.schema` accepte : chaque constructeur, ses options, le
mot-clé JSON Schema 2020-12 qu’il émet, et les valeurs de `format`. Les options suivent le vocabulaire de JSON Schema
en `snake_case` ([glossaire](glossary.md#types-and-validation)). Pour savoir comment les utiliser, lisez
[Valider des valeurs avec des schémas](../../../../user/en/guide/make-it-serious/validate-with-schemas/).

Une option inconnue, une option d’un mauvais type ou un intervalle incohérent (`minimum` au-dessus de `maximum`) lève
`hecate.core.ArgumentError` à la déclaration, avec la liste des options acceptées.

## Types de base {#base-types}

| Constructeur | Accepte | Émet |
|---|---|---|
| `schema.string(options?)` | une chaîne Lua | `type: string` |
| `schema.integer(options?)` | un entier Lua ; `1.0` et `1.5` sont refusés | `type: integer` |
| `schema.number(options?)` | tout nombre Lua | `type: number` |
| `schema.boolean()` | `true`, `false` | `type: boolean` |
| `schema.null()` | `json.null` seulement | `type: null` |
| `schema.any()` | toute valeur, `json.null` comprise | `{}` (aucune contrainte) |

## Options de chaîne {#string-options}

| Option | Type | Émet | Code de violation |
|---|---|---|---|
| `min_length` | entier | `minLength` | `min_length` |
| `max_length` | entier | `maxLength` | `max_length` |
| `pattern` | motif Lua | `pattern`, traduit en ECMA-262 | `pattern` |
| `format` | l’un des formats ci-dessous | `format` | `format` |
| `logger` | objet avec `warning(message, fields)` | rien | aucun |

- Les longueurs comptent des caractères UTF-8. Une chaîne qui n’est pas de l’UTF-8 valide reçoit la violation
  `invalid_utf8` quand une longueur est déclarée.
- `pattern` est un motif Lua, non une expression régulière. Ancrez-le (`^...$`) et déclarez `max_length` : un motif Lua
  peut revenir en arrière. L’émission traduit exactement un sous-ensemble et refuse `%b`, `%f`, la capture de position
  `()` et les octets non ASCII, avec une `ArgumentError` à l’émission. Un motif mal formé (`ab%`, `(a`, `[a`) est
  refusé à la déclaration.
- `logger` reçoit, à la déclaration, un avertissement pour un motif qui ne peut pas être émis. Sans lui, le journaliseur
  par défaut de `hecate.log` le reçoit quand ce module est chargé.
- `pattern` et `format` ne sont pas vérifiés sur une chaîne qui a déjà une violation `invalid_utf8` ou `max_length`.
  Sans `max_length`, une chaîne de plus de 65536 octets n’est pas appariée : elle reçoit une violation `pattern` (ou
  `format`) avec `context.reason = "too_long_for_pattern"`.

## Formats {#formats}

`format` accepte ces valeurs. Toute autre valeur est refusée à la déclaration, avec la liste des formats acceptés. Les
vérifications sont des sous-ensembles prudents des normes.

| Format | Accepte | Norme |
|---|---|---|
| `uuid` | 8-4-4-4-12 chiffres hexadécimaux avec traits d’union, dans l’une ou l’autre casse | RFC 9562 (forme textuelle) |
| `date` | `YYYY-MM-DD`, une vraie date du calendrier (années bissextiles comprises) | RFC 3339 `full-date` |
| `date-time` | une `date`, `T` ou `t`, `hh:mm:ss`, une fraction facultative, puis `Z`, `z` ou `+hh:mm`/`-hh:mm` ; une seconde 60 est acceptée | RFC 3339 `date-time` |
| `email` | un seul `@`, une partie locale non vide, un domaine à points sans étiquette vide ; ni espace ni caractère de contrôle ; au plus 254 octets | RFC 5321 (longueur) |
| `ipv4` | un quadruplet à points, chaque partie de 0 à 255, sans zéro initial | RFC 2673, section 3.2 |
| `uri` | un schéma suivi de `:`, seulement des caractères non réservés, réservés et encodés en pourcentage | RFC 3986 |

Les autres formats de JSON Schema (`hostname`, `ipv6`, `time`, `uri-reference`, ...) ne sont pas pris en charge.

## Options de nombre {#number-options}

`schema.integer` et `schema.number` prennent les mêmes options.

| Option | Type | Émet | Code de violation |
|---|---|---|---|
| `minimum` | nombre | `minimum` | `minimum` |
| `maximum` | nombre | `maximum` | `maximum` |
| `exclusive_minimum` | nombre | `exclusiveMinimum` | `exclusive_minimum` |
| `exclusive_maximum` | nombre | `exclusiveMaximum` | `exclusive_maximum` |
| `multiple_of` | nombre entier supérieur à 0 | `multipleOf` | `multiple_of` |

`multiple_of` refuse un diviseur fractionnaire comme `0.01` : utilisez des entiers en
[unités mineures](glossary.md#types-and-validation), ou une `string` avec un `pattern` pour un nombre fixe de décimales.

## Constantes {#constants}

| Constructeur | Accepte | Émet | Code de violation |
|---|---|---|---|
| `schema.literal(value)` | exactement `value` | `const` | `literal` |
| `schema.enumeration({ "a", "b" })` | l’une des constantes | `enum` | `enum` |
| `schema.enumeration(core_enumeration)` | le nom d’un membre ; `build` donne le membre | `type: string`, `enum` | `enum` |

## Objets et dictionnaires {#objects-and-maps}

| Constructeur | Options | Émet |
|---|---|---|
| `schema.object(properties, options?)` | `additional_properties` (booléen, `false` par défaut) | `type: object`, `properties`, `required`, `additionalProperties` |
| `schema.map(value, options?)` | `min_properties`, `max_properties` (entiers) | `type: object`, `additionalProperties: <value>`, `minProperties`, `maxProperties` |

- Chaque propriété d’un `object` est obligatoire, sauf si elle est enveloppée (tableau suivant). Une propriété non
  déclarée est la violation `additional_properties` ; une propriété manquante est `required`.
- Un `map` a des clés de chaîne non déclarées à l’avance, toutes avec le schéma `value`. Il n’y a pas de schéma de clé.

### Enveloppes de propriété {#property-wrappers}

| Enveloppe | Signification | Émet |
|---|---|---|
| `schema.optional(inner)` | la propriété peut être absente | le schéma de `inner` ; la propriété n’est pas dans `required` |
| `schema.nullable(inner)` | la valeur peut aussi être `json.null` | `anyOf: [<inner>, { type: null }]` |
| `schema.default(inner, value)` | absente : `coerce` et `build` (pas PATCH) fournissent une copie de `value` | le schéma de `inner` avec `default` |

## Tableaux {#arrays}

`schema.array(item, options?)` :

| Option | Type | Émet | Code de violation |
|---|---|---|---|
| `min_items` | entier | `minItems` | `min_items` |
| `max_items` | entier | `maxItems` | `max_items` |
| `unique_items` | booléen | `uniqueItems` | `unique_items` |
| `delimiter` | chaîne non vide, `","` par défaut | rien | aucun |

`delimiter` est la façon dont `coerce` découpe un texte (un paramètre de requête, par exemple) en éléments. Les JSON
Pointers des éléments sont indexés à partir de 0.

## Types somme {#sum-types}

| Constructeur | Signification | Émet |
|---|---|---|
| `schema.union(alternatives)` | une valeur acceptée par au moins une alternative ([type somme](glossary.md#types-and-validation)) | `anyOf` |
| `schema.tagged_union(tag, variants)` | `variants` associe un nom à un schéma `object` ; la propriété `tag` contient le nom | `oneOf`, chaque variante avec son étiquette en `const` |

Une `union` refuse à la déclaration toute alternative qui accepte null, sauf `schema.any()` : écrivez
`schema.nullable(schema.union(...))`. Préférez `tagged_union` pour des objets qui diffèrent par une étiquette : elle
aiguille sur l’étiquette et coûte moins cher.

## Noms et classes {#names-and-classes}

| Constructeur | Signification | Émet |
|---|---|---|
| `schema.of(Class)` | le schéma d’une classe qui implémente `schema.Representable` ([schéma lié à une classe](glossary.md#types-and-validation)) | `$ref` vers `$defs/<class name>` |
| `schema.named(name, inner)` | un schéma en ligne à qui l’on donne un nom | `$ref` vers `$defs/<name>` |

Deux corps différents sous un même nom dans une même émission lèvent `ArgumentError`.

## Mots-clés jamais émis {#keywords-that-are-never-emitted}

L’émission couvre `type`, `enum`, `const`, les mots-clés numériques, de chaîne, de tableau et d’objet ci-dessus,
`properties`, `required`, `additionalProperties`, `items`, `anyOf`, `oneOf`, `default`, `format`, `$defs` et `$ref`
local. Ces mots-clés de JSON Schema n’ont pas de constructeur : `allOf`, `not`, `if`, `then`, `else`, `contains`,
`prefixItems`, `patternProperties`, `propertyNames`, `dependentSchemas`, `dependentRequired`,
`unevaluatedProperties`, `unevaluatedItems`, `$id`, les ancres, `$dynamicRef`, `$ref` distant et les mots-clés
`content`.

Un prédicat écrit en Lua (`refine`) n’est pas proposé : JSON Schema ne pourrait pas l’exprimer, et le contrat émis
serait plus lâche que la vérification.

## Codes de violation {#violation-codes}

Chaque [violation](glossary.md#types-and-validation) a un `path` (JSON Pointer, RFC 6901), un `code`, un `message` et
un `context`. Les codes sont stables.

| Code | Champs de contexte | Levée par |
|---|---|---|
| `type` | `expected`, `received` | tout genre, pour une valeur d’un autre type |
| `required` | `property` | `object` ; `tagged_union` sans son étiquette |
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
| `depth_limit` | `max_depth` | tout conteneur, au-delà de 1000 niveaux, ou au-delà de `limits.max_depth` quand il est plus bas |
| `complexity_limit` | `max_steps` | un appel qui dépense plus de 1 000 000 d’étapes |
| `too_many_violations` | `max` | un appel qui garde 100 violations ; elle remplace la 101e |

`context.reason` de `pattern` et de `format` vaut `too_long_for_pattern`, ou `malformed_pattern` pour un `pattern` dont
Lua a renoncé à l’appariement.

## Voir aussi {#see-also}

- [Valider des valeurs avec des schémas](../../../../user/en/guide/make-it-serious/validate-with-schemas/)
- [Schémas et contrats](../../../../user/en/guide/discover/schemas-and-contracts/)
- La référence générée de [`hecate.schema`](schema/index.md)
