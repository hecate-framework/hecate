---
description: Pourquoi hecate.schema décrit les types comme des données d’exécution, en quoi validation, coercition et build diffèrent, ce que l’ensemble de présence enregistre, et les bornes et limites à connaître.
order: 3
source_revision: fe3b69f68372b7c204b43562203dca17fb321953
---

# Schémas et contrats

Cette page explique comment `hecate.schema` modélise les types, et pourquoi.

Pour des recettes, voir [Valider des valeurs avec des schémas](../make-it-serious/validate-with-schemas.md). La spécification
complète est [schemas-and-contracts.md](https://github.com/hecate-framework/hecate/blob/main/docs/architecture/schemas-and-contracts.md)
dans le dépôt, et la référence de code est [`hecate.schema`](../../reference/schema/index.md).

## Les schémas sont des données d’exécution

Un [schéma](../../reference/glossary.md#types-and-validation) (*schema*) est la déclaration d’un type. Dans hecate, c’est
une valeur Lua ordinaire et immuable. Ce n’est pas un commentaire, une entrée de générateur de code ni un type qui
n’existe qu’à la compilation. Lua n’a pas de types statiques à lire : la déclaration elle-même est donc le type.

C’est ce qui rend hecate orienté contrat (*contract-first*). Une seule valeur pilote tous les usages d’un type :

- la validation d’un contenu décodé ;
- la coercition des textes d’un chemin, d’une chaîne de requête ou des champs d’en-tête ;
- les instances que reçoit une action ;
- le document JSON Schema 2020-12 du contrat.

Le contrat ne peut pas s’écarter du code, parce qu’il n’y a pas de seconde description à tenir à jour.

Chaque schéma se compile une seule fois, à la déclaration, en fermetures. Une requête ne parcourt pas la description.

## Le vocabulaire des types

Le vocabulaire est celui de la littérature. Le [glossaire](../../reference/glossary.md#types-and-validation) définit chaque
terme.

| Terme | Signification | Dans `hecate.schema` |
|---|---|---|
| type raffiné (*refinement type*) | un type de base restreint par des prédicats | `integer` avec `minimum = 1` |
| type produit (*product type*) | un enregistrement de composants nommés | `object` |
| type somme (*sum type*) | une valeur qui est exactement l’une de plusieurs variantes | `union`, `tagged_union` |

Les membres d’un `object` sont des propriétés, le terme de JSON Schema.

## Validation, coercition et build

Trois opérations lisent une valeur par rapport à un schéma. Elles répondent à des questions différentes.

| Opération | Entrée | Réponse |
|---|---|---|
| `validate` | contenu JSON décodé | la valeur est-elle conforme ? Ne change rien |
| `coerce` | les textes d’un chemin, d’une requête ou des champs d’en-tête | la valeur typée, avec les valeurs par défaut fournies |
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

`validate` est pure. Elle renvoie toutes les [violations](../../reference/glossary.md#types-and-validation)
(*violations*), chacune avec un chemin JSON Pointer, un code et un message. Un client voit donc toutes ses erreurs d’un
coup.

`validate` ne convertit jamais et ne fournit jamais de valeur. `integer` refuse `1.0` et un texte comme `"42"`.

### Coercition

La [coercition](../../reference/glossary.md#types-and-validation) (*coercion*), la conversion d’un texte en valeur typée,
existe parce que les textes ne sont pas du JSON. Une valeur de requête est toujours une chaîne, et le schéma connaît le
type qu’elle devrait avoir.

Les règles sont strictes :

- `integer` lit un signe moins facultatif et des chiffres ;
- `boolean` ne lit que `true` et `false` ;
- `nullable` ne convertit jamais un texte en null. Seule une constante null, comme `schema.literal(json.null)`, lit le
  texte `null`.

Le contenu JSON n’est pas converti, parce que JSON porte déjà des types. Une chaîne là où un nombre est attendu est une
erreur à signaler.

### Build

[`build`](../../reference/glossary.md#types-and-validation) valide d’abord, puis fabrique les instances. Une partie
déclarée avec `schema.of(Class)` devient une instance de cette classe. Son `init` n’est pas appelé, parce que la
validation a déjà garanti que les attributs sont conformes.

Avec `coerce = true`, `build` convertit d’abord les textes, puis construit. Une classe comme un filtre de liste se
construit alors à partir d’une chaîne de requête en un seul appel.

### Représentation

La réponse suit le chemin inverse. [`represent`](../../reference/glossary.md#types-and-validation) fait passer une instance
par son schéma et renvoie des valeurs simples, sa [représentation](../../reference/glossary.md#types-and-validation)
(*representation*) :

- les attributs que le schéma déclare, et eux seuls : un attribut non déclaré ne fuit jamais ;
- les membres d’énumération sous la forme de leurs noms ;
- les parties imbriquées, les tableaux, les tables associatives et les unions, converties récursivement.

Le noyau encode ensuite ce résultat simple avec `json.encode`. Une instance devient des valeurs simples, puis du JSON,
et `hecate.json` ignore tout des classes.

`represent` ne valide pas, puisqu’une réponse non conforme est un bogue du serveur. Elle est bornée par la même garde de
profondeur et le même budget de travail que les autres opérations : un cycle dans le graphe d’objets se termine donc par
une erreur `depth_limit`.

Un attribut qui a été envoyé comme `null` est représenté comme `null`. Le décodage, le build, `represent` et l’encodage
redonnent alors le même contenu.

## L’ensemble de présence et PATCH

Un POST ou un PUT porte une ressource entière. Un attribut absent vaut `nil`, et la validation n’échoue que si
l’attribut est requis.

Un PATCH porte une partie d’une ressource : deux affirmations différentes se ressemblent donc dans l’instance :

- un attribut absent signifie inchangé ;
- un attribut qui est un `null` explicite signifie effacé.

Les deux valent `nil` dans l’instance. hecate garde la différence dans un
[ensemble de présence](../../reference/glossary.md#types-and-validation) (*presence set*) : les noms des attributs qui
étaient présents dans le contenu, `null` explicite compris. Lisez-le avec `schema.sent(instance, name)`.

L’ensemble vit dans une table annexe à clés faibles, en dehors de l’instance. L’instance ne contient que ses
attributs : `pairs` et `json.encode` ne voient rien d’autre. Une instance qui n’a pas été construite par `build` n’a
simplement rien envoyé.

L’alternative aurait été de stocker `json.null` comme valeur d’un attribut effacé. Elle a été rejetée, parce que tout
lecteur de l’attribut aurait alors dû tester une valeur sentinelle.

Un PATCH n’assouplit que les propriétés requises de l’objet de premier niveau. Un objet imbriqué est remplacé en bloc,
pas fusionné : il reste donc strict.

Les valeurs par défaut ne s’appliquent jamais à un PATCH, parce qu’une valeur par défaut ferait d’un attribut inchangé
un attribut modifié. Avec les autres méthodes, `sent` reste faux pour un attribut rempli par une valeur par défaut, de
sorte qu’une action peut savoir ce que le client a réellement envoyé.

## Pourquoi les classes possèdent les noms de schémas

Un contrat d’API a des composants nommés, et quelqu’un doit posséder les noms. Dans hecate, c’est la classe : son
schéma est un [schéma lié à une classe](../../reference/glossary.md#types-and-validation) (*class-bound schema*).

Une classe déclare une fonction de niveau classe `schema()`. L’[interface](../../reference/glossary.md#object-model-and-architecture)
`schema.Representable` l’exige, et `schema.of` refuse une classe qui ne déclare pas cette interface. Un autre schéma ou
une route nomme la classe elle-même avec `schema.of(Class)`, jamais une chaîne.

Cela donne un seul endroit pour chaque nom et une seule fonction pour chaque type. La validation, la coercition, le
build et l’émission appellent tous la même fonction, et le résultat est mis en cache parce qu’il est immuable.

L’émission écrit chaque classe une seule fois dans `$defs` et y fait référence. Les types récursifs fonctionnent parce
que la résolution est paresseuse, et un cycle se referme avec un `$ref`.

Un schéma sans classe est mis en ligne et jamais nommé. `named` est le choix explicite pour un schéma en ligne qui n’a
pas de classe. Deux définitions différentes sous un même nom sont une erreur, pas une fusion silencieuse : un contrat ne
change donc jamais de sens à cause de l’ordre des déclarations.

## Bornes de sûreté

Les schémas valident du contenu non fiable : chaque appel est donc borné.

- **Profondeur.** L’imbrication est limitée à 1000 niveaux, le même maximum que `json.decode` et `json.encode`. La clé
  de configuration `limits.max_depth` peut abaisser les deux au démarrage, jamais les relever. Le décodeur refuse un
  contenu plus profond avant que `schema` ne le voie. Une table construite à la main peut quand même être plus
  profonde. Une violation `depth_limit` arrête alors l’appel au chemin où elle a été atteinte, au lieu d’épuiser la
  pile.
- **Budget de travail.** Un appel dépense au plus 1 000 000 d’étapes, une par conteneur visité ou alternative essayée :
  c’est son [budget de travail](../../reference/glossary.md#types-and-validation) (*work budget*). Au-delà, l’appel se
  termine par une violation `complexity_limit`. Le budget est un dernier recours : les autres gardes maintiennent les
  schémas ordinaires très en dessous.
- **Unions à échec rapide.** Une `union` décide chaque alternative en
  [mode à échec rapide](../../reference/glossary.md#types-and-validation) (*fail-fast mode*), à sa première violation,
  propriétés littérales d’abord. Elle mémorise sa réponse par table pendant un appel. Sans cela, une union récursive de
  conteneurs coûte un temps exponentiel en sa profondeur.
- **`tagged_union`.** Quand les variantes se distinguent par une propriété constante, préférez-la à une `union`. Elle
  lit l’étiquette une fois, valide une variante et rapporte les violations de cette variante. C’est la somme la moins
  coûteuse et aussi l’erreur la plus claire.

## Limites à connaître

Certaines différences entre Lua et JSON Schema ne peuvent pas être supprimées. hecate les documente au lieu de les
cacher, et n’approxime jamais en silence.

### Motifs Lua et ECMA-262

`pattern` est un motif Lua, pas une expression régulière. L’émission traduit exactement un sous-ensemble ASCII défini,
et refuse le reste : `%b`, `%f`, la capture de position `()`, les octets non ASCII et une classe complémentée dans un
ensemble (`[%W]`), entre autres.

Lua apparie des octets, et ECMA-262 apparie des unités de code UTF-16. Ainsi `.`, les ensembles niés et les classes
niées peuvent diverger sur une entrée non ASCII. Pour une entrée ASCII, les deux s’accordent.

Les motifs Lua peuvent aussi revenir en arrière (*backtrack*) : les motifs doivent donc être ancrés. Une chaîne de plus
de 65536 octets sans `max_length` n’est jamais appariée : elle reçoit une violation `pattern` avec `context.reason`
valant `too_long_for_pattern`.

### Octets et points de code

`min_length` et `max_length` comptent des points de code, comme le fait JSON Schema, et une chaîne qui n’est pas de
l’UTF-8 bien formé est une violation. `pattern` apparie des octets.

### Tables construites à la main, très profondes

L’égalité structurelle de `unique_items` s’arrête à la garde de profondeur (1000 niveaux). Deux tables encore
différentes en dessous sont traitées comme différentes, jamais par un débordement de pile. Un contenu décodé ne peut pas
atteindre cette profondeur.

### `1.0` et integer

`integer` n’accepte que des entiers Lua. JSON Schema ne distingue pas `1` de `1.0` : les `integer`, `const` et `enum`
émis acceptent donc aussi `1.0`. C’est le seul écart documenté entre validateur et contrat, verrouillé par un test.

### Flottants binaires et `multiple_of`

Les flottants binaires ne savent pas exprimer un pas décimal : le reste de `19.99` par `0.01` n’est pas nul.
`multiple_of` ne prend donc que des diviseurs entiers. Pour des décimales, utilisez des entiers en
[unités mineures](../../reference/glossary.md#types-and-validation) (*minor units*) ou une chaîne avec un motif.

### État par appel

Les validateurs, convertisseurs, constructeurs et représenteurs gardent leurs compteurs et leurs caches dans un état de
module. Chaque appel public réinitialise cet état à son début.

Une métaméthode d’un objet utilisateur (un `__index` ou un `__pairs`) qui cède la main pendant un appel pourrait
entrelacer deux appels exécutés dans des coroutines différentes. Ces métaméthodes ne doivent pas suspendre.

### Null et unions

Une union ne doit pas contenir null : `nullable` est le seul moyen pour une propriété d’accepter null. `union` refuse
donc à la déclaration toute alternative qui accepte null, et demande `nullable(union(...))`. Le refus est une
`ArgumentError`, pas une violation. Il couvre `null`, `nullable`, un littéral null et une énumération contenant null.

`any` n’est pas refusé : il accepte toutes les valeurs par un choix explicite.

### Constructions non prises en charge

Une construction que JSON Schema ne peut pas exprimer exactement n’est pas autorisée.

L’émission couvre `type`, `enum`, `const`, les raffinements numériques, de chaîne, de tableau et d’objet, `properties`,
`required`, `additionalProperties`, `items`, `anyOf`, `oneOf`, `default`, `format`, `$defs` et le `$ref` local. `oneOf`
n’est émis que par `tagged_union` : une `union` est un `anyOf`.

Ces mots-clés ne sont pas émis, comme limite délibérée : `allOf`, `not`, `if`, `then` et `else`, `contains`,
`prefixItems`, `patternProperties`, `propertyNames`, `dependentSchemas`, `dependentRequired`,
`unevaluatedProperties`, `unevaluatedItems`, `$id`, les ancres, `$dynamicRef`, le `$ref` distant et les mots-clés
`content`. Ils sont hors du périmètre tant qu’aucun consommateur n’en a besoin.

`refine`, un prédicat personnalisé, n’est pas proposé. Un prédicat ne peut pas être émis en JSON Schema : le contrat
émis serait donc plus permissif que le validateur.

### Prévu, non implémenté

Les générateurs de valeurs d’exemple (`generate`, `generate_invalid`, portés par le paquet `test`) n’existent pas encore.
La génération de fichiers `---@meta` pour LuaLS (portée par `doc` ou `cli`) non plus.

## Lectures associées

- [Valider des valeurs avec des schémas](../make-it-serious/validate-with-schemas.md), les recettes.
- [Mots-clés et formats de schéma](../../reference/schema-keywords-and-formats.md), chaque constructeur, option et code.
- [Encoder et décoder du JSON](../handle-real-traffic/encode-and-decode-json.md), le codec qui partage la limite de profondeur.
- Le [glossaire](../../reference/glossary.md).
