---
description: Encoder et décoder du JSON avec hecate.json, distinguer entiers et flottants, écrire null et les tableaux vides, borner une entrée hostile et lire les erreurs de décodage.
hecate: "0.x"
lua: "5.5"
order: 6
source_revision: 76389cebbaa19104cfd5ef494ef13ec4ba2138b8
---

# Encoder et décoder du JSON

Ce guide montre comment lire et écrire du texte JSON ([RFC 8259](https://www.rfc-editor.org/rfc/rfc8259)) avec
`hecate.json`. Il est écrit pour hecate 0.x et Lua 5.5.

`hecate.json` n’a pas de solution de repli en Lua pur : il a besoin de son module natif. Dans un clone du dépôt,
construisez-le une fois avec `lua tools/run.lua build-native json`.

## Décoder un texte

`json.decode(text, options?)` transforme un texte JSON en valeur Lua.

<!-- example: packages/json/examples/hecate.json.decode.lua -->
```lua
-- Decoding returns Lua integers for integer literals and floats otherwise; `[]`
-- and `{}` keep their kind through markers, so an empty array round-trips.
local json = require("hecate.json")

local value = json.decode('{"count":3,"ratio":0.5,"items":[]}')
print(("%s %s %s %s"):format(math.type(value.count), math.type(value.ratio), json.is_array(value.items), json.encode(value.items)))
-- Prints: integer float true []
```

Les nombres gardent leur nature. Un littéral entier devient un entier Lua, et tout autre nombre devient un flottant.

Un `[]` vide et un `{}` vide se ressemblent en Lua : une table vide. `decode` marque donc chaque tableau et chaque objet.
`json.is_array(value)` et `json.is_object(value)` lisent la marque, et `encode` s’en sert pour réécrire le même texte.

## Borner une entrée hostile

Deux options de `decode` bornent ce qu’un texte non fiable peut coûter :

| Option | Défaut | Borne |
|---|---|---|
| `max_depth` | 1000 | l’imbrication des tableaux et des objets, de 1 à 1000 |
| `max_size` | 16 Mio | la longueur du texte, en octets |

Un texte au-delà d’une borne lève une `DecodeError` :

```lua
local json = require("hecate.json")

local ok, err = pcall(json.decode, "[[1]]", { max_depth = 1 })
print(ok, err.context.reason)
-- Prints: false	depth_limit
ok, err = pcall(json.decode, "[1, 2, 3]", { max_size = 4 })
print(ok, err.context.reason)
-- Prints: false	size_limit
```

Le défaut de `max_depth` est aussi son plafond : vous pouvez l’abaisser, jamais le relever. Ne relevez `max_size` que
pour un texte de confiance.

## Encoder une valeur

`json.encode(value, options?)` transforme une valeur Lua en texte JSON compact.

<!-- example: packages/json/examples/hecate.json.encode.lua -->
```lua
-- Encoding keeps the difference between integers and floats, writes `json.null`
-- explicitly, and orders members with `canonical` so that the text is stable.
local json = require("hecate.json")

print(json.encode({ b = 1, a = 2.0, c = json.null }, { canonical = true }))
-- Prints: {"a":2.0,"b":1,"c":null}
```

Un flottant est toujours écrit avec un point ou un exposant. Ainsi `2.0` reste un flottant lorsque le texte est décodé
de nouveau, et `1` reste un entier.

### Écrire null et les tableaux vides

Lua ne peut pas garder un `nil` en fin de table : `encode` ne peut donc pas le voir. Écrivez `json.null` pour un `null`
JSON.

Une table vide n’a aucun élément qui indique sa nature, et `encode` l’écrit comme un objet. Marquez un tableau vide
avec `json.array()`, ou un objet vide avec `json.object()` :

```lua
local json = require("hecate.json")

local order = { id = 7, note = json.null, lines = json.array() }
print(json.encode(order, { canonical = true }))
-- Prints: {"id":7,"lines":[],"note":null}
print(json.encode({}))
-- Prints: {}
```

### Mettre en forme et ordonner le texte

- `pretty = true` écrit un membre ou un élément par ligne, indenté de deux espaces.
- `indent` règle l’indentation : un nombre d’espaces, ou une chaîne d’espaces et de tabulations. Il implique `pretty`.
- `canonical = true` ordonne les membres de chaque objet par unités de code UTF-16 de leurs noms
  ([RFC 8785](https://www.rfc-editor.org/rfc/rfc8785)), si bien que la même valeur donne toujours le même texte.

```lua
local json = require("hecate.json")

print(json.encode({ 1, 2 }, { indent = 4 }))
-- Prints: [
--     1,
--     2
-- ]
```

Sans `canonical`, les membres d’un objet sont écrits dans un ordre non défini.

Pour signer ou calculer une empreinte, `canonical = "rfc8785"` écrit le schéma complet de canonicalisation JSON (JCS).

## Lire une erreur de décodage

Un texte que `decode` rejette lève une `DecodeError`. Son contexte dit pourquoi, dans `context.reason`, et où, sous la
forme `offset`, `line` et `column`.

<!-- example: packages/json/examples/hecate.json.DecodeError.lua -->
```lua
-- A rejected text raises a `DecodeError` whose context names the reason and the
-- position.
local json = require("hecate.json")

local ok, err = pcall(json.decode, "[1, 2")
print(("%s %s %d %d"):format(ok, err.context.reason, err.context.line, err.context.column))
-- Prints: false syntax 1 6
```

`decode` rejette aussi certains textes que la RFC 8259 permet, parce que les analyseurs ne s’accordent pas sur eux :

- les noms de membres dupliqués ;
- les demi-paires de substitution isolées ;
- une marque d’ordre des octets ;
- les nombres hors de l’intervalle des doubles.

Trois raisons n’ont pas de position :

- `duplicate_member_name` : l’analyseur (yyjson) n’en conserve pas pour elle ;
- `size_limit` : le texte entier est trop long ;
- `out_of_memory` : le décodeur n’a pas pu allouer de mémoire. C’est un échec de ressource, pas un défaut du texte.

Le tableau des raisons et la conduite à tenir pour chacune se trouvent dans le
[README du paquet](https://github.com/hecate-framework/hecate/blob/main/packages/json/README.md).

## Voir aussi

- Référence : [`hecate.json`](../reference/json/index.md), [`DecodeError`](../reference/json/DecodeError.md).
