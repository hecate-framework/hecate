---
description: Pourquoi hecate.schema décrit les types comme des données d’exécution, en quoi la validation, la coercition et la construction diffèrent, ce que l’ensemble de présence enregistre, et les bornes et limites à connaître.
order: 4
source_hash: aeaa0250b2207696
---

# Schémas et contrats

*Pourquoi un schéma est-il une valeur ordinaire, et que permet-il ?*

Un [schéma](../../reference/glossary.md#types-and-validation) dit à quoi peut ressembler une donnée : « un objet avec un
`title` qui est un texte non vide et un `year` qui est un nombre entier ». La plupart des frameworks gardent cet énoncé
dans des commentaires, dans un second fichier ou dans un type qui disparaît quand le programme s’exécute. hecate le
garde comme une valeur Lua. Cette page explique comment `hecate.schema` modélise les types, et pourquoi c’est la base
du contrat.

```mermaid
flowchart TD
    S["Schéma<br/>(une valeur Lua)"] --> V["validate<br/>le contenu"]
    S --> C["coerce<br/>les textes"]
    S --> B["build<br/>les instances"]
    S --> J["émettre<br/>JSON Schema"]
```

Les quatre flèches sont les quatre usages d’une même valeur. Les sections ci-dessous expliquent chacun d’eux, puis les
limites à connaître. Si vous voulez seulement utiliser des schémas, la page de recettes ci-dessous est un départ plus
rapide.

Pour les recettes, voyez [Valider des valeurs avec des schémas](../make-it-serious/validate-with-schemas.md). La
spécification complète est
[schemas-and-contracts.md](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/schemas-and-contracts.md)
dans le dépôt, et la référence de code est [`hecate.schema`](../../reference/schema/index.md).

## Les schémas sont des données d’exécution

Un [schéma](../../reference/glossary.md#types-and-validation) est la déclaration d’un type. Dans hecate, c’est une
valeur Lua ordinaire et immuable. Ce n’est ni un commentaire, ni l’entrée d’un générateur de code, ni un type qui
n’existe qu’à la compilation. Lua n’a pas de types statiques à lire : la déclaration elle-même est le type.

C’est ce qui rend hecate fondé sur le contrat. Une seule valeur pilote tous les usages d’un type :

- la validation du contenu décodé ;
- la coercition des textes d’un chemin, d’une chaîne de requête ou des champs d’en-tête ;
- les instances que reçoit une action ;
- le document JSON Schema 2020-12 du contrat.

Le contrat ne peut pas dériver du code, parce qu’il n’y a pas de seconde description à tenir à jour.

Chaque schéma se compile une fois, à la déclaration, en fermetures. Une requête ne parcourt pas la description.

## Le vocabulaire des types

Le vocabulaire est celui de la littérature. Le [glossaire](../../reference/glossary.md#types-and-validation) définit
chaque terme.

| Terme | Signification | Dans `hecate.schema` |
|---|---|---|
| type raffiné | un type de base restreint par des prédicats | `integer` avec `minimum = 1` |
| type produit | un enregistrement de composants nommés | `object` |
| type somme | une valeur qui est exactement l’une de plusieurs variantes | `union`, `tagged_union` |

Les membres d’un `object` sont des propriétés, le terme de JSON Schema.

## Validation, coercition et construction

Trois opérations lisent une valeur par rapport à un schéma. Elles répondent à des questions différentes.

| Opération | Entrée | Réponse |
|---|---|---|
| `validate` | contenu JSON décodé | la valeur est-elle conforme ? Ne change rien |
| `coerce` | les textes d’un chemin, d’une requête ou de champs d’en-tête | la valeur typée, avec les valeurs par défaut fournies |
| `build` | contenu JSON décodé, ou textes avec `coerce = true` | une instance de la classe de chaque partie |

Le même schéma donne des réponses différentes à `validate` et à `coerce` :

```lua
local schema = require("hecate.schema")

local count = schema.integer({ minimum = 0 })
print((count:validate(42)), (count:validate("42")), (count:validate(1.0)))
-- Prints: true	false	false
print(count:coerce("42"))
-- Prints: true	42
```

### Validation

`validate` est pure. Elle renvoie toutes les [violations](../../reference/glossary.md#types-and-validation), chacune
avec un chemin JSON Pointer, un code et un message. Un client voit donc toutes ses erreurs à la fois.

`validate` ne convertit jamais et ne fournit jamais de valeur. `integer` refuse `1.0` et un texte tel que `"42"`.

### Coercition

La [coercition](../../reference/glossary.md#types-and-validation), la conversion d’un texte en valeur typée, existe
parce que les textes ne sont pas du JSON. Une valeur de requête est toujours une chaîne, et le schéma connaît le type
qu’elle devrait avoir.

Les règles sont strictes :

- `integer` lit un signe moins facultatif et des chiffres.
- `boolean` lit seulement `true` et `false`.
- `nullable` ne convertit jamais un texte en null. Seule une constante null, comme `schema.literal(json.null)`, lit le
  texte `null`.

Le contenu JSON n’est pas converti par coercition, parce que JSON porte déjà des types. Une chaîne là où un nombre est
attendu est une erreur à signaler.

### Construction

[`build`](../../reference/glossary.md#types-and-validation) valide d’abord, puis fabrique les instances. Une partie
déclarée avec `schema.of(Class)` devient une instance de cette classe. Son `init` n’est pas appelé, parce que la
validation a déjà garanti que les attributs sont conformes.

Avec `coerce = true`, `build` convertit d’abord les textes, puis construit. Une classe comme un filtre de liste se
construit alors à partir d’une chaîne de requête en un seul appel.

### Représentation

La réponse va dans l’autre sens. [`represent`](../../reference/glossary.md#types-and-validation) fait passer une
instance par son schéma et renvoie des valeurs simples, sa
[représentation](../../reference/glossary.md#types-and-validation) :

- les attributs que le schéma déclare, et seulement ceux-là : un attribut non déclaré ne fuit jamais ;
- les membres d’énumération sous la forme de leurs noms ;
- les parties imbriquées, les tableaux, les dictionnaires et les unions, convertis récursivement.

Le noyau encode ensuite ce résultat simple avec `json.encode`. Une instance passe en valeurs simples, puis en JSON, et
`hecate.json` ignore tout des classes.

`represent` ne valide pas, puisqu’une réponse non conforme est un bogue du serveur. Elle est bornée par la même garde de
profondeur et le même budget de travail que les autres opérations : un cycle dans le graphe d’objets se termine donc par
une erreur `depth_limit`.

Un attribut qui a été envoyé comme `null` est représenté comme `null`. Décoder, construire, représenter et encoder
redonnent alors le même contenu.

## L’ensemble de présence et PATCH

Un POST ou un PUT porte une ressource entière. Un attribut absent vaut `nil`, et la validation n’échoue que si
l’attribut est requis.

Un PATCH porte une partie d’une ressource : deux énoncés différents se ressemblent donc dans l’instance :

- un attribut absent signifie inchangé ;
- un attribut égal à un `null` explicite signifie effacé.

Les deux valent `nil` dans l’instance. hecate garde la différence dans un
[ensemble de présence](../../reference/glossary.md#types-and-validation) : les noms des attributs qui étaient présents
dans le contenu, `null` explicite compris. Lisez-le avec `schema.sent(instance, name)`.

L’ensemble vit dans une table annexe à clés faibles, en dehors de l’instance. L’instance ne contient que ses
attributs : `pairs` et `json.encode` ne voient rien d’autre. Une instance qui n’a pas été construite par `build` n’a
simplement rien envoyé.

L’alternative aurait été de stocker `json.null` comme valeur d’un attribut effacé. Elle a été rejetée, parce que chaque
lecteur de l’attribut aurait alors dû tester une valeur sentinelle.

Un PATCH assouplit uniquement les propriétés requises de l’objet de plus haut niveau. Un objet imbriqué est remplacé en
bloc, non fusionné : il reste donc strict.

Les valeurs par défaut ne s’appliquent jamais à un PATCH, parce qu’une valeur par défaut transformerait un attribut
inchangé en attribut modifié. Avec les autres méthodes, `sent` reste faux pour un attribut rempli par une valeur par
défaut : une action peut donc distinguer ce que le client a réellement envoyé.

## Pourquoi les classes possèdent les noms de schémas

Un contrat d’API a des composants nommés, et quelqu’un doit posséder les noms. Dans hecate, c’est la classe : son schéma
est un [schéma lié à une classe](../../reference/glossary.md#types-and-validation).

Une classe déclare un `schema()` de niveau classe. L’[interface](../../reference/glossary.md#object-model-and-architecture)
`schema.Representable` l’exige, et `schema.of` refuse une classe qui ne déclare pas cette interface. Un autre schéma ou
une route nomme la classe elle-même avec `schema.of(Class)`, jamais une chaîne.

Cela donne un seul endroit pour chaque nom et une seule fonction pour chaque type. La validation, la coercition, la
construction et l’émission appellent toutes la même fonction, et le résultat est mis en cache parce qu’il est immuable.

L’émission écrit chaque classe une fois dans `$defs` et s’y réfère. Les types récursifs fonctionnent parce que la
résolution est paresseuse, et un cycle se ferme avec un `$ref`.

Un schéma sans classe est incorporé et jamais nommé. `named` est le choix explicite pour un schéma en ligne qui n’a pas
de classe. Deux définitions différentes sous un même nom sont une erreur, non une fusion silencieuse : un contrat ne
change donc jamais de sens à cause de l’ordre des déclarations.

## Bornes de sécurité

Les schémas valident un contenu non fiable : chaque appel est donc borné.

- **Profondeur.** L’imbrication est limitée à 1000 niveaux, le même maximum que `json.decode` et `json.encode`. La clé
  de configuration `limits.max_depth` peut abaisser les deux au démarrage, jamais les relever. Le décodeur refuse un
  contenu plus profond avant que `schema` ne le voie. Une table construite à la main peut encore être plus profonde. Une
  violation `depth_limit` arrête alors l’appel au chemin où elle a été atteinte, au lieu d’épuiser la pile.
- **Budget de travail.** Un appel dépense au plus 1 000 000 d’étapes, une par conteneur visité ou alternative essayée :
  c’est son [budget de travail](../../reference/glossary.md#types-and-validation). Au-delà, l’appel se termine par une
  violation `complexity_limit`. Le budget est un filet de sécurité : les autres gardes maintiennent les schémas
  ordinaires très en dessous.
- **Unions à échec rapide.** Une `union` décide de chaque alternative en
  [mode à échec rapide](../../reference/glossary.md#types-and-validation), à sa première violation, propriétés
  littérales d’abord. Elle mémorise sa réponse par table pendant un appel. Sans cela, une union récursive de
  conteneurs coûte un temps exponentiel dans sa profondeur.
- **`tagged_union`.** Quand des variantes diffèrent par une propriété constante, préférez-la à une `union`. Elle lit
  l’étiquette une fois, valide une variante et rapporte les violations de cette variante. C’est la somme la moins
  chère et aussi l’erreur la plus claire.

## Limites à connaître

Certaines différences entre Lua et JSON Schema ne peuvent pas être supprimées. hecate les documente au lieu de les
cacher, et n’approxime jamais en silence.

### Motifs Lua et ECMA-262

`pattern` est un motif Lua, pas une expression régulière. L’émission traduit exactement un sous-ensemble ASCII défini,
et refuse le reste : `%b`, `%f`, la capture de position `()`, les octets non ASCII et une classe complémentée à
l’intérieur d’un ensemble (`[%W]`), entre autres.

Lua compare des octets, et ECMA-262 compare des unités de code UTF-16. Ainsi `.`, les ensembles niés et les classes
niées peuvent différer sur une entrée non ASCII. Pour une entrée ASCII, les deux s’accordent.

Les motifs Lua peuvent aussi revenir en arrière (*backtrack*) : il faut donc les ancrer. Une chaîne de plus de 65536
octets sans `max_length` n’est jamais comparée : elle reçoit une violation `pattern` avec `context.reason` valant
`too_long_for_pattern`.

### Octets et points de code

`min_length` et `max_length` comptent des points de code, comme le fait JSON Schema, et une chaîne qui n’est pas de
l’UTF-8 bien formé est une violation. `pattern` compare des octets.

### Tables profondes construites à la main

L’égalité structurelle de `unique_items` s’arrête à la garde de profondeur (1 000 niveaux). Deux tables encore
différentes en dessous sont traitées comme différentes, jamais par un débordement de pile. Un contenu décodé ne peut
pas atteindre cette profondeur.

### `1.0` et entier

`integer` n’accepte que des entiers Lua. JSON Schema ne distingue pas `1` de `1.0` : les `integer`, `const` et `enum`
émis acceptent donc aussi `1.0`. C’est l’unique écart documenté entre validateur et contrat, figé par un test.

### Flottants binaires et `multiple_of`

Les flottants binaires ne peuvent pas exprimer un pas décimal : le reste de `19.99` par `0.01` n’est pas nul.
`multiple_of` ne prend donc que des diviseurs entiers. Pour des décimales, utilisez des entiers en
[unités mineures](../../reference/glossary.md#types-and-validation) ou une chaîne avec un motif.

### État par appel

Les validateurs, les convertisseurs de coercition, les constructeurs et les représenteurs gardent leurs compteurs et
leurs caches dans un état de niveau module. Chaque appel public réinitialise cet état à son début.

Une métaméthode d’un objet utilisateur (un `__index` ou un `__pairs`) qui cède la main pendant un appel pourrait
entrelacer deux appels qui s’exécutent dans des coroutines différentes. De telles métaméthodes ne doivent pas se
suspendre.

### Null et unions

Une union ne doit pas contenir null : `nullable` est le seul moyen pour une propriété d’accepter null. `union` refuse
donc à la déclaration toute alternative qui accepte null, et demande `nullable(union(...))`. Le refus est une
`ArgumentError`, pas une violation. Il couvre `null`, `nullable`, un littéral null et une énumération contenant null.

`any` n’est pas refusé : il accepte toute valeur par un choix explicite.

### Constructions non prises en charge

Une construction que JSON Schema ne peut pas exprimer exactement n’est pas autorisée.

L’émission couvre `type`, `enum`, `const`, les raffinements numériques, de chaînes, de tableaux et d’objets,
`properties`, `required`, `additionalProperties`, `items`, `anyOf`, `oneOf`, `default`, `format`, `$defs` et `$ref`
local. `oneOf` n’est émis que par `tagged_union` : une `union` est `anyOf`.

Ces mots-clés ne sont pas émis, par une limite délibérée : `allOf`, `not`, `if`, `then` et `else`, `contains`,
`prefixItems`, `patternProperties`, `propertyNames`, `dependentSchemas`, `dependentRequired`,
`unevaluatedProperties`, `unevaluatedItems`, `$id`, les ancres, `$dynamicRef`, `$ref` distant et les mots-clés
`content`. Ils sont hors de portée tant qu’aucun consommateur n’en a besoin.

`refine`, un prédicat personnalisé, n’est pas proposé. Un prédicat ne peut pas être émis en JSON Schema : le contrat
émis serait donc plus lâche que le validateur.

## Valeurs d’exemple et types pour l’éditeur

Deux autres usages d’un schéma vivent hors de `hecate.schema`. `test.generate` rend une valeur d’exemple valide, et
`test.generate_invalid` une valeur cassée à un seul endroit avec la violation attendue
([Tester une application](../start/test-an-application.md)). `hecate generate meta` écrit le fichier `---@meta` des
schémas d’une application, pour qu’un éditeur connaisse leurs types.

## Aller plus loin

- [Valider des valeurs avec des schémas](../make-it-serious/validate-with-schemas.md) : les recettes, avec l’étagère de
  livres.
- [Mots-clés et formats de schéma](../../reference/schema-keywords-and-formats.md) : chaque constructeur, option et
  code.
- [Encoder et décoder du JSON](../handle-real-traffic/encode-and-decode-json.md) : le codec qui partage la limite de
  profondeur.
- [Servir et exporter le contrat](../make-it-serious/serve-and-export-the-contract.md) : transformer les schémas de vos
  routes en document OpenAPI.
- Le [glossaire](../../reference/glossary.md).
