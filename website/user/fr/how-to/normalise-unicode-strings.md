---
description: Mettre des chaînes UTF-8 en forme de normalisation C ou D avec hecate.unicode, comparer des noms qui se ressemblent, lire les erreurs et savoir quelle version d’Unicode est utilisée.
hecate: "0.x"
lua: "5.5"
order: 22
source_revision: 66fb6c65ed7071de570ac44c3f223f67f0c9b1da
---

# Normaliser des chaînes Unicode

Ce guide montre comment comparer et stocker du texte qui peut s’écrire de plusieurs façons, avec `hecate.unicode`. Il
est écrit pour hecate 0.x et Lua 5.5.

Un même texte visible peut correspondre à plusieurs chaînes d’octets. « café » peut se terminer par la lettre U+00E9,
ou par la lettre `e` suivie de l’accent combinant U+0301. Un système de fichiers sous macOS écrit la seconde forme,
un système sous Linux garde ce qu’on lui a donné. Deux chaînes qui désignent le même texte sont *canoniquement
équivalentes* (Unicode Standard, section 3.7) ; les *formes de normalisation* choisissent une écriture pour chaque
classe de chaînes équivalentes (UAX #15).

`hecate.unicode` fournit les deux formes canoniques. Ses tables viennent du rock `hecate-unicode-data` : la version
d’Unicode est donc celle de ce rock, pas celle du framework.

## Comparer des noms en forme de normalisation C

`unicode.nfc(text)` renvoie la forme composée : une lettre et ses marques deviennent la lettre précomposée quand elle
existe. Normalisez les deux côtés avant de comparer, ou normalisez une fois avant de stocker :

<!-- example: packages/unicode/examples/hecate.unicode.nfc.lua -->
```lua
-- "café" typed with a letter and a combining accent, and "café" with one
-- precomposed letter, are two byte strings. In Normalization Form C they are
-- one, so they can be compared, stored and used as keys.
local unicode = require("hecate.unicode")

local typed = "cafe\u{301}"
local stored = "caf\u{E9}"
print(("%s %s"):format(typed == stored, unicode.nfc(typed) == unicode.nfc(stored)))
-- Prints: false true
```

Cela fonctionne pour toute écriture qui a une composition dans la base de caractères Unicode (Unicode Character
Database) : le latin avec plusieurs marques, le cyrillique, le grec avec tonos, le hangul, et les singletons de
compatibilité comme le signe angström (U+212B), qui devient la lettre U+00C5. Une chaîne qui ne contient que des
caractères ASCII est renvoyée telle quelle, sans copie.

Plusieurs marques combinantes sur une même lettre sont d’abord mises dans l’*ordre canonique*, si bien que l’ordre dans
lequel un clavier les a produites n’importe pas : `a`, U+0301, U+0323 et `a`, U+0323, U+0301 donnent la même chaîne.

Un point de code que la version d’Unicode utilisée n’assigne pas passe sans changement.

## Décomposer en forme de normalisation D

`unicode.nfd(text)` renvoie la forme décomposée : chaque lettre est séparée en sa base et ses marques, dans l’ordre
canonique. Une syllabe hangul devient ses jamos conjoints par calcul :

<!-- example: packages/unicode/examples/hecate.unicode.nfd.lua -->
```lua
-- Normalization Form D splits a letter into its base and its marks. A Hangul
-- syllable becomes its conjoining jamo, computed and not looked up.
local unicode = require("hecate.unicode")

local syllable = "\u{AC01}"
print(("%d %d"):format(utf8.len(syllable), utf8.len(unicode.nfd(syllable))))
-- Prints: 1 3
```

`unicode.is_nfc(text)` et `unicode.is_nfd(text)` indiquent si une chaîne est déjà dans une forme. Elles normalisent
puis comparent : elles coûtent autant que `nfc` et `nfd`.

## Lire une erreur

Une chaîne qui n’est pas de l’UTF-8 bien formé (un octet isolé, une forme trop longue, un substitut) lève une
`InvalidUtf8Error`. Son `context.position` est l’octet, compté à partir de 1, du premier octet invalide :

<!-- example: packages/unicode/examples/hecate.unicode.InvalidUtf8Error.lua -->
```lua
-- A string that is not well-formed UTF-8 raises an error object of the Hecate
-- hierarchy; `context.position` is the 1-based byte of the first invalid byte.
local unicode = require("hecate.unicode")

local ok, err = pcall(unicode.nfc, "caf\xE9")
---@cast err any
print(("%s %s %d"):format(ok, err.code, err.context.position))
-- Prints: false hecate.unicode.InvalidUtf8Error 4
```

Une valeur qui n’est pas une chaîne lève une `ArgumentError`. Si le `hecate-unicode-data` installé a une disposition de
tables que cette version de `hecate-unicode` ne connaît pas, le premier appel lève une `DataFormatError` qui nomme
les deux versions.

## Connaître et changer la version d’Unicode

`unicode.unicode_version` est la version d’Unicode des tables installées, par exemple `"18.0.0"`. Pour utiliser une
version d’Unicode plus récente, installez un `hecate-unicode-data` plus récent ; rien d’autre ne change :

```sh
luarocks install hecate-unicode-data
```

La politique de stabilité de la normalisation Unicode garantit que la forme d’une chaîne composée de caractères déjà
assignés ne change jamais. Des processus qui tournent sur des versions différentes des données s’accordent sur toute
chaîne de ce genre ; ils ne diffèrent que sur un caractère que la version plus récente assigne, et que l’ancienne
laisse inchangé. Une mise à jour progressive n’exige aucune coordination, et rien de ce que vous stockez ne dépend de
la version.

Il n’existe aucun réglage pour remplacer les tables à l’exécution. `hecate-unicode-data` est publié sous la licence
Unicode v3, `hecate-unicode` sous la licence MIT.

## Ce qui n’est pas fourni

Les formes de compatibilité (NFKC et NFKD), la transformation et le pliage de casse, la segmentation en graphèmes et
en mots, et le classement (*collation*) ne font pas partie de `hecate.unicode`. La décision est consignée dans l’ADR
0032 du dépôt.
