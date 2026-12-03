---
description: Pourquoi deux noms d’auteurs d’apparence identique ne sont pas égaux, ce que sont les points de code et les octets UTF-8, et comment mettre un texte en forme normalisée C ou D avec hecate.unicode pour qu’il se compare, se stocke et serve de clé correctement.
order: 7
source_revision: 952eac11b10977c3bfb25d13363506bd35b98bf2
---

# Normaliser des chaînes Unicode

*Deux noms d’auteurs paraissent exactement identiques à l’écran, et mon code dit qu’ils diffèrent. Pourquoi, et que
faire ?*

L’étagère stocke des auteurs. Une bibliothécaire tape « Márquez », et un import issu d’un autre système apporte aussi
« Márquez ». L’étagère liste désormais le même auteur deux fois, et aucun `==` ne trouve le doublon. Rien ne cloche dans
les yeux du lecteur ni dans la comparaison : les deux chaînes sont réellement des octets différents. Cette page explique
pourquoi, et le petit outil de `hecate.unicode` qui y remédie.

## 1. Un texte est fait de nombres, et les nombres sont des octets

Un ordinateur stocke des nombres. Pour stocker du texte, chaque caractère reçoit un nombre, son **point de code**
(*code point*), dans la norme **Unicode** : `A` est U+0041, `é` est U+00E9, `😀` est U+1F600. Les fichiers et les
réseaux transportent des octets, donc les points de code sont écrits sous forme d’octets dans un **encodage**. Hecate
emploie **UTF-8** : les points de code d’ASCII prennent un octet, les autres de deux à quatre.

```mermaid
flowchart LR
    A["caractère<br/>é"] --> B["point de code<br/>U+00E9"]
    B --> C["octets UTF-8<br/>C3 A9"]
```

À retenir : une chaîne est faite d’octets, et `==` compare des octets. Deux chaînes ne sont égales que si elles
contiennent les mêmes octets, quelle que soit leur apparence.

## 2. La même lettre, deux graphies

Unicode possède un **accent combinant**, U+0301, qui se rattache à la lettre qui le précède. Ainsi « á » peut s’écrire
avec un seul point de code, la lettre précomposée U+00E1, ou avec deux : la lettre `a` suivie de l’accent U+0301. Les
deux s’affichent « á ». La norme Unicode (section 3.7) les dit *canoniquement équivalentes* : c’est le même texte, écrit
autrement.

D’où viennent les deux graphies ? Des claviers et des méthodes de saisie différents produisent l’une ou l’autre. Un
système de fichiers sous macOS écrit les noms sous la seconde forme, alors que sous Linux il garde ce qu’on lui a donné.
Un texte copié depuis une page web, un tableur ou une base de données arrive sous la forme qu’a choisie l’outil de son
auteur. Le script ci-dessous montre le nom de l’auteur sous les deux formes, et ce que cela provoque :

<!-- example: examples/bookshelf-network/tour/names_spellings.lua -->
```lua
-- Two spellings of one author name: they look the same and are not equal. Run
-- it from the project directory: `hecate run tour/names_spellings.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

--- The code points of a text, written as `U+XXXX`.
local function points(text)
  local list = {}
  for _, point in utf8.codes(text) do list[#list + 1] = ("U+%04X"):format(point) end
  return table.concat(list, " ")
end

-- A librarian types the name with the accented letter on the keyboard; an
-- import from a file system that stores letters and accents apart writes it
-- the other way. Both read "Márquez".
local typed = "M\u{E1}rquez"
local imported = "Ma\u{301}rquez"
print(typed, imported)
-- Prints: Márquez	Márquez
print(points(typed))
-- Prints: U+004D U+00E1 U+0072 U+0071 U+0075 U+0065 U+007A
print(points(imported))
-- Prints: U+004D U+0061 U+0301 U+0072 U+0071 U+0075 U+0065 U+007A

-- Not one byte string, so not equal, not the same key of a table, not the
-- same length.
print(typed == imported, #typed, #imported)
-- Prints: false	8	9

-- A shelf that keys its authors by name holds the same author twice.
local shelf = { [typed] = true, [imported] = true, ["Jane Austen"] = true }
local count = 0
for _ in pairs(shelf) do count = count + 1 end
print(count)
-- Prints: 3
```

Le premier affichage montre deux noms qui se lisent pareil. Les deux lignes suivantes montrent pourquoi ils diffèrent :
le premier a sept points de code, le second huit, parce que le `a` et son accent sont séparés. La comparaison vaut
`false`, les longueurs en octets sont 8 et 9, et une table indexée par le nom contient trois entrées au lieu de deux :
« Márquez » deux fois. Une vérification de doublon, une recherche, un index unique et une clé de cache échouent tous de
la même façon.

## 3. Normaliser : choisir une seule graphie

Les **formes normalisées** ([UAX #15](https://www.unicode.org/reports/tr15/)) choisissent une graphie pour chaque classe
de chaînes équivalentes. `hecate.unicode` fournit les deux formes canoniques.

```mermaid
flowchart TD
    A["typed<br/>U+00E1"] --> N["unicode.nfc"]
    B["imported<br/>U+0061 U+0301"] --> N
    N --> C["une seule chaîne<br/>U+00E1"]
```

La **forme normalisée C** (*Normalization Form C*, NFC) est la forme *composée* : une lettre et ses marques deviennent
la lettre précomposée quand il en existe une. C’est la forme qu’emploient la plus grande partie du web et la plupart des
bases de données, et la bonne valeur par défaut pour stocker et comparer du texte. Normalisez les deux côtés avant de
comparer, ou normalisez une seule fois, à l’entrée, avant de stocker :

<!-- example: examples/bookshelf-network/tour/names_normalise.lua -->
```lua
-- Normalization Form C makes the two spellings one, and the shelf holds each
-- author once. Run it from the project directory:
-- `hecate run tour/names_normalise.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local unicode = require("hecate.unicode")

local typed = "M\u{E1}rquez"
local imported = "Ma\u{301}rquez"

-- The composed form, for both.
print(unicode.nfc(typed) == unicode.nfc(imported), #unicode.nfc(imported))
-- Prints: true	8
print(unicode.is_nfc(typed), unicode.is_nfc(imported))
-- Prints: true	false

-- Normalise once, at the door: what the shelf stores and compares is the
-- composed form.
local shelf = {}
for _, name in ipairs({ typed, imported, "Jane Austen" }) do
  shelf[unicode.nfc(name)] = true
end
local count = 0
for _ in pairs(shelf) do count = count + 1 end
print(count)
-- Prints: 2
```

Remarquez les trois affichages. Après `nfc`, les deux noms sont égaux, et celui qui a été importé est revenu à huit
octets. `is_nfc` dit si une chaîne est déjà sous la forme : le nom tapé l’est, le nom importé ne l’est pas. (Elle
normalise et compare, donc elle coûte autant que `nfc` ; appelez directement `nfc`.) Et l’étagère, qui indexe ses
auteurs par le nom normalisé, contient maintenant deux entrées : Márquez une seule fois.

Normalisez **à la frontière** où le texte entre dans votre programme ou en sort en vue d’une comparaison : le corps d’une
requête, un nom de fichier, un import. Faites-le une fois, et gardez la valeur normalisée ; tous les `==`, recherches et
index suivants s’accordent alors. La forme est stable : normaliser une chaîne déjà normalisée ne change rien, et une
chaîne faite uniquement d’ASCII est renvoyée telle quelle, sans copie.

## 4. L’autre forme, l’ordre des marques, et les erreurs

`unicode.nfd(text)` renvoie la forme **décomposée** : chaque lettre est séparée en sa base et ses marques. C’est le
miroir de NFC, et c’est rarement celle que vous stockez, mais certains systèmes (les noms de fichiers macOS)
l’emploient, et c’est ainsi que l’on démonte une lettre. Les marques d’une même lettre viennent dans un **ordre
canonique**, de sorte que l’ordre dans lequel un clavier les a produites n’a pas d’importance. Certains points de code
n’existent que pour la compatibilité avec d’anciennes normes, comme le signe angström, et sont remplacés par la lettre
ordinaire :

<!-- example: examples/bookshelf-network/tour/names_forms.lua -->
```lua
-- The other form, the order of marks and a string that is not UTF-8. Run it
-- from the project directory: `hecate run tour/names_forms.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local unicode = require("hecate.unicode")

--- The code points of a text, written as `U+XXXX`.
local function points(text)
  local list = {}
  for _, point in utf8.codes(text) do list[#list + 1] = ("U+%04X"):format(point) end
  return table.concat(list, " ")
end

-- Normalization Form D is the other choice: letters and marks apart.
print(points(unicode.nfd("M\u{E1}rquez")))
-- Prints: U+004D U+0061 U+0301 U+0072 U+0071 U+0075 U+0065 U+007A

-- Marks on one letter come in a canonical order, whatever the keyboard did.
local one = "a\u{301}\u{323}"
local other = "a\u{323}\u{301}"
print(one == other, unicode.nfc(one) == unicode.nfc(other))
-- Prints: false	true

-- A Hangul syllable splits into its jamo by arithmetic, and the angstrom sign
-- becomes the letter A with a ring.
print(utf8.len(unicode.nfd("\u{AC01}")), points(unicode.nfc("\u{212B}")))
-- Prints: 3	U+00C5

-- A string that is not UTF-8 is refused, with the position of the first
-- wrong byte.
local ok, err = pcall(unicode.nfc, "Garc\xEDa")
---@cast err any
print(ok, err.code, err.context.position)
-- Prints: false	hecate.unicode.InvalidUtf8Error	5
```

Lisez les affichages. Le nom décomposé a l’accent séparé, comme l’avait le nom importé. Deux ordres des marques sur un
même `a` sont des chaînes différentes, et une seule chaîne une fois normalisées. Une syllabe hangûl devient trois lettres
conjointes (`3`), par arithmétique et sans table, et le signe angström U+212B devient la lettre `Å` U+00C5. Le dernier
affichage est une erreur : une chaîne qui n’est pas de l’UTF-8 bien formé (un octet isolé, une forme trop longue, un
substitut) lève une `InvalidUtf8Error` dont `context.position` est l’octet, compté à partir de 1, du premier octet qui
n’est pas valide. Ici l’octet `\xED` est le `í` en Latin-1 : le texte venait d’un autre encodage. Une valeur qui n’est
pas une chaîne lève une `ArgumentError`.

Un point de code que la version d’Unicode employée n’attribue pas passe sans changement. Plusieurs marques sur une même
lettre, et les nombreuses écritures qui ont des compositions (le latin avec plusieurs marques, le cyrillique, le grec
avec tonos, le hangûl) fonctionnent toutes de la même façon.

## 5. Quelle version d’Unicode, et ce qui n’est pas fourni

Les tables de `hecate.unicode` viennent du rock `hecate-unicode-data`, donc la version d’Unicode est celle de ce rock,
pas celle du cadre applicatif. `unicode.unicode_version` est la version des tables installées, par exemple `"18.0.0"`.
Pour en employer une plus récente, installez un `hecate-unicode-data` plus récent ; rien d’autre ne change :

```sh
luarocks install hecate-unicode-data
```

La politique de stabilité de la normalisation Unicode garantit que la forme d’une chaîne faite de caractères déjà
attribués ne change jamais. Des processus qui tournent sur des versions différentes des données s’accordent sur toute
chaîne de ce genre ; ils ne diffèrent que sur un caractère que la version plus récente attribue, et que la plus ancienne
laisse inchangé. Une mise à niveau progressive n’a besoin d’aucune coordination, et rien de ce que vous stockez ne
dépend de la version. Il n’existe aucun réglage pour remplacer les tables à l’exécution. `hecate-unicode-data` est
publié sous la licence Unicode v3, `hecate-unicode` sous la licence MIT.

Non fournis : les formes de **compatibilité** (NFKC et NFKD, qui fusionnent aussi des sosies comme la ligature `ﬁ` et la
paire de lettres `fi`), la conversion et le pliage de casse, la segmentation en graphèmes et en mots, et le classement
(l’ordre dans lequel une langue trie ses noms). La décision est consignée dans l’ADR 0032 du dépôt. Une comparaison
« sans tenir compte de la casse » n’est donc pas un travail pour `nfc`.

## Pour aller plus loin

- [Valider des valeurs avec des schémas](../make-it-serious/validate-with-schemas.md) : l’endroit où le texte d’une
  requête entre dans l’application, et les règles contre lesquelles on peut le vérifier.
- [Encoder et décoder du JSON](../handle-real-traffic/encode-and-decode-json.md) : comment le texte voyage en JSON dans
  le corps d’une requête ou d’une réponse.
- [Le modèle de transport](transport-model.md) : pourquoi ce sont des octets, et non des caractères, qu’un flux
  transporte.
- Référence : [`hecate.unicode`](../../reference/unicode/index.md).
