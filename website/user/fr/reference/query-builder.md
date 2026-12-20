---
description: Le vocabulaire de hecate.query, le constructeur de requêtes - la correspondance entre algèbre relationnelle et SQL, les opérateurs, instructions et définitions qu’il construit, NULL, les erreurs et les genres de nœuds que lit un traducteur.
order: 6
source_hash: cf5b874f7679bd54
---

<!-- Hand-written reference page (not generated): keep it in step with packages/query/README.md and
docs/architecture/data-access.md. -->

# Le constructeur de requêtes

`hecate.query` décrit des requêtes de base de données sous forme de valeurs immuables, dans le vocabulaire de l’algèbre
relationnelle. Il ne connaît aucun dialecte SQL et aucune base de données. Cette page est la vue d’ensemble de son
vocabulaire. La signature de chaque fonction est dans la référence générée de [`hecate.query`](query/index.md).

## Algèbre relationnelle et SQL

Chaque opérateur du constructeur de requêtes porte un nom de l’algèbre relationnelle. Ce tableau dit en quelle clause
SQL il devient quand le paquet `sql` écrit l’instruction.

| Algèbre relationnelle (API de hecate) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (aussi `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

Une [sélection](glossary.md#relational-algebra-and-sql) est le `WHERE` de SQL. Une projection est la liste du `SELECT`.
Les mots viennent de l’algèbre relationnelle de Codd (1970), comme l’explique le [glossaire](glossary.md).

## Une première requête

`query.relation(name, options)` donne les attributs d’une relation (une table vue depuis le programme), et
`query.from(relation)` démarre une requête sur elle. Un opérateur prend une requête et en renvoie une nouvelle. Cet
exemple construit une sélection, une projection, un tri et une limite.

<!-- example: packages/query/examples/hecate.query.relation.lua -->
```lua
-- A selection (SQL `WHERE`) and a projection (SQL `SELECT`) build an
-- immutable value; every literal is a bound parameter. `query.relation` gives
-- the attributes of a relation, `query.from` starts the query over it.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local q = query.from(users)
  :selection(users.active:equals(true))
  :projection(users.id, users.email)
  :ordering(users.id:descending())
  :limit(20)

print(q.kind)
-- Prints: limit
local selected = query.from(users):selection(users.active:equals(true))
local predicate = selected.predicate --[[@as hecate.query.Comparison]]
print(predicate.right.kind)
-- Prints: parameter
print((predicate.right --[[@as hecate.query.Parameter]]).value)
-- Prints: true

-- Building never changes the receiver: the relation is still the bare one.
print(query.from(users).kind)
-- Prints: relation

-- A namespace holds only attributes, so no attribute name is refused: `name`,
-- `kind` and `limit` are columns like any other.
local author = query.relation("author")
print(author.name.name, author.kind.name, author.limit.name)
-- Prints: name	kind	limit

-- With `attribute_names` the namespace is closed: an unknown attribute raises.
local _, err = pcall(function() return users.emial end)
print(err.context.reason)
-- Prints: unknown_attribute
```

Deux règles découlent de cet exemple.

- Un constructeur ne modifie jamais son receveur. Il renvoie un nouveau nœud : une requête peut donc être partagée et
  prolongée sans risque.
- Un littéral n’est jamais écrit dans une instruction. Il devient un nœud `parameter`, que le traducteur lie. Une requête
  construite à partir d’une saisie d’utilisateur ne peut pas injecter de SQL. La seule exception est une
  [définition de schéma de base de données](#définitions-de-schéma-de-base-de-données), qui ne lie rien : ses littéraux
  sont des nœuds `constant`.
- Le texte d’un arbre, `tostring(node)`, n’affiche jamais une valeur liée : un `parameter` est montré par son type,
  `parameter(<string>)`, car le texte finit dans des journaux et des messages d’erreur. `node:describe({ values = true })`
  montre les valeurs et sert aux tests.
- Un nom (relation, attribut, alias, schéma de base de données, contrainte, index) est une chaîne non vide d’UTF-8 valide,
  d’au plus 128 octets, sans caractère de contrôle. Tout autre nom est refusé (`invalid_name`). Un arbre a au plus 256
  nœuds de profondeur (`too_deep`) et une liste contient au plus 10000 éléments (`too_many_items`).

La valeur que renvoie `query.relation` est un espace de noms d’attributs et rien d’autre : lire une clé chaîne
quelconque renvoie l’attribut de ce nom (la même valeur à chaque fois), écrire lève une erreur, et il n’a ni membre, ni
méthode, ni nom réservé. Ainsi `author.name`, `author.kind` et `author.limit` sont des attributs comme les autres, et un
nom qui est un mot-clé de Lua se lit avec `author["end"]`. Ce n’est pas un nœud de l’arbre : `query.from(namespace)`
donne la requête sur lui, et tout endroit qui prend une relation (une entrée de jointure, la cible d’une instruction,
une sous-requête) prend l’espace de noms.

Les options de `query.relation` sont `alias` (renommage, ρ : il qualifie les attributs), `database_schema` (un
[schéma de base de données](glossary.md#data) qui qualifie la relation) et `attribute_names`. Avec `attribute_names`,
l’espace de noms est fermé : lire un attribut non déclaré lève `InvalidNameError` avec la raison `unknown_attribute`,
qui liste les noms déclarés. Sans lui, l’espace de noms est ouvert. `query.relation(query, { alias = "x" })` fait une
[table dérivée](glossary.md#data) d’une requête ; l’alias est obligatoire (`unnamed_input`).

## Opérateurs d’une requête

Une `QueryExpression` est la requête sur une relation (`query.from`) ou le résultat d’un opérateur. Ces opérateurs en construisent une.

| Opérateur | Sens |
|---|---|
| `selection(predicate)` | garder les n-uplets qui satisfont le prédicat |
| `projection(...)` | choisir les éléments du résultat |
| `ordering(...)` | trier ; donnez toutes les clés à un seul appel, un `ordering` directement sur un `ordering` est refusé (`ordering_of_ordering`) |
| `limit(count)`, `offset(count)` | un entier non négatif ; un `offset` directement sur un `limit` est refusé (`offset_of_limit`) : écrivez `offset(m):limit(n)` |
| `distinct()` | supprimer les doublons |

Une `selection` après un `limit` ou un `grouping` est permise : elle filtre le résultat de la requête qui précède. Le
renommage (ρ) d’une relation ou d’une requête est l’option `alias` de `query.relation`.

## Jointures, opérateurs ensemblistes et groupement

Une jointure combine deux entrées. Cet exemple joint deux relations, groupe le résultat et garde les groupes qui
passent un prédicat. Rien n’est rendu : c’est `hecate.sql` qui s’en charge.

<!-- example: packages/query/examples/hecate.query.join.lua -->
```lua
-- A join, a grouping and a having: the relational algebra (⋈, γ) in the
-- API of the query builder. Nothing is rendered here; `hecate.sql` does that.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

local revenue = query.from(users)
  :join(orders, orders.user_id:equals(users.id))
  :grouping(users.id)
  :having(query.sum(orders.total):greater_than(100))
  :projection(users.id, query.sum(orders.total):rename("revenue"))

print(revenue.kind)
-- Prints: projection
local having = revenue.input --[[@as hecate.query.Having]]
print(having.kind)
-- Prints: having
local grouping = having.input --[[@as hecate.query.Grouping]]
local join = grouping.input --[[@as hecate.query.Join]]
print(join.join_type)
-- Prints: inner

-- A sub-query is a value: the users that have an order.
local with_orders = query.from(users):selection(query.from(orders):selection(orders.user_id:equals(users.id)):exists())
print(with_orders.predicate.kind)
-- Prints: exists

-- A self-join needs an alias: the same relation under another name.
local managers = query.relation("users", { attribute_names = { "id", "email" }, alias = "managers" })
local pairs_of = query.from(users):join(managers, managers.id:equals(users.id))
print((pairs_of.right --[[@as hecate.query.Relation]]).alias)
-- Prints: managers
```

- **Jointures.** `left:join(right, on)` est la jointure interne. `left_join`, `right_join` et `full_join` prennent aussi
  un prédicat. `cross_join(right)` n’en prend pas.
- **Qualificateurs.** Le qualificateur d’une entrée est son alias, sinon son nom. Deux entrées de même qualificateur
  sont refusées (`ambiguous_qualifier`) : donnez un `alias` à l’une, c’est ainsi qu’on écrit une auto-jointure. Une
  condition qui lit un autre qualificateur est refusée (`unknown_qualifier`). Une entrée qui est une sélection ou une
  projection est refusée (`unnamed_input`) : faites-en d’abord une table dérivée, avec `query.relation(query, { alias })`.
- **Opérateurs ensemblistes.** `union`, `intersection` et `difference` prennent deux requêtes de même arité, vérifiée
  quand les deux sont connues (`arity_mismatch`). `union_all`, `intersection_all` et `difference_all` gardent les
  doublons. `query:arity()` donne l’arité, ou `nil` quand elle n’est pas connue.
- **Agrégats.** `query.count(operand?)` (`COUNT(*)` sans opérande), `count_distinct`, `sum`, `average`, `minimum` et
  `maximum`. Un agrégat d’un agrégat est refusé (`nested_aggregate`). Un agrégat dans une sélection, une condition de
  jointure ou une clé de groupement est refusé (`aggregate_misplaced`) : utilisez `having` ou une projection.
- **Groupement.** `query:grouping(...keys)` est le `GROUP BY` de SQL. `:having(predicate)` n’est permis que sur un
  groupement ou un having (`not_grouped`).
- **Sous-requêtes.** `query:scalar()` est une requête utilisée comme valeur, à un seul attribut. `query:exists()` et
  `expression:in_query(q)` sont les tests ; `negation()` donne `NOT EXISTS` et `NOT IN`. `scalar`, `exists` et `negation`
  sont des méthodes seulement.
- **Expressions de table communes.** `query.common_table(name, definition, options)` et `query.with(definitions, body)`.
  Une table récursive déclare les noms de ses attributs et prend une fonction qui reçoit sa propre relation et renvoie
  un `union` ou un `union_all`. Rien n’est évalué.

## Expressions

Les constructeurs d’une `Expression` sont : `equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`,
`greater_than_or_equal`, `is_null`, `is_not_null`, `between(low, high)`, `in_list(items)`, `like(pattern, escape?)`,
`conjunction(...)`, `disjunction(...)`, `negation()`, `plus`, `minus`, `times`, `divided_by`, `modulo`,
`ascending(nulls?)`, `descending(nulls?)` et `rename(name)`. L’argument `nulls` vaut `"first"`, `"last"` ou `nil`.
`query.conjunction(list)` et `query.disjunction(list)` joignent une liste de prédicats (un tableau ou les arguments) ; les
méthodes joignent le receveur et les prédicats qui suivent.

`query.raw(text, parameters?)` est un fragment brut. Chaque `?` du texte est un marqueur lié, et `??` est un `?`
littéral (le traducteur écrit `?`). Le texte ne contient pas de NUL (`invalid_text`). L’`escape` de `like` est un seul
caractère ASCII qui n’est pas un caractère de contrôle.

### NULL

Le `nil` de Lua n’est jamais un opérande : c’est une erreur, de raison `missing_operand`. Le NULL de la base de données
est `query.null`, une expression qui peut être projetée. On ne le compare jamais avec un opérateur, car `x = NULL` n’est
jamais vrai. Testez-le avec `is_null()` et `is_not_null()`.

## Instructions de manipulation de données

`query.insert`, `query.update` et `query.delete` construisent des instructions. Une instruction n’est pas une requête
(`is_statement`, classe `query.Statement`) : tout endroit qui attend une requête la refuse (`not_a_query`).

- `query.insert(relation, attribute_names)`, puis `:values(tuple...)` (un tableau par n-uplet) ou `:from(query)`
  (`INSERT ... SELECT`). La source se fixe une seule fois (`source_already_set`). `query.default` est le `DEFAULT` de SQL. La
  cible est l’espace de noms d’une relation, sans alias.
- `query.update(relation, { attribute = value })` et `query.delete(relation)`, puis `:where(predicate)` ou
  `:all_rows()`. Aucun des deux n’est silencieux. `where` après `all_rows`, et l’inverse, est `conflicting_scope`.
- `statement:check()` refuse une instruction incomplète : un `insert` sans source, un `update` ou un `delete` sans
  `where` ni `all_rows()` (`incomplete_statement`). **Chaque traducteur l’appelle en premier.**
- `:returning(...)` sur les trois instructions, une seule fois (`returning_already_set`). Le traducteur vérifie que le
  dialecte a la capacité (`RETURNING`, `OUTPUT`). `where`, `all_rows` et `returning` sont de vraies méthodes de
  chaque classe, avec leur propre type de retour.

Pas encore fournis : `on_conflict` (upsert), `UPDATE ... FROM`, `DELETE ... USING`, `DEFAULT VALUES` et `WITH` avant une
instruction.

## Définitions de schéma de base de données

L’API de définition construit des nœuds qui décrivent un [schéma de base de données](glossary.md#data) : les relations,
contraintes et index d’une base. Ce sont aussi des instructions (`is_definition`, classe `query.DefinitionStatement`) et non des
requêtes. Le paquet `migration` les ordonne et `hecate.sql` les rend.

Tous les constructeurs sont regroupés sous `query.definition`. Le premier argument est l’objet créé, supprimé ou modifié.

| Groupe | Fonctions de `query.definition` |
|---|---|
| Types portables, `types` | `small_integer`, `integer`, `big_integer`, `text`, `boolean`, `binary`, `date`, `time`, `timestamp`, `timestamp_with_time_zone`, `uuid`, `json`, `decimal(precision, scale?)`, `varchar(length)` |
| Attribut | `attribute_definition(name, type, { not_null?, default?, identity? })` |
| Contraintes | `primary_key`, `unique`, `foreign_key` (actions `no_action`, `restrict`, `cascade`, `set_null`, `set_default`), `check` |
| Relations | `create_relation`, `drop_relation` (`if_exists`), `rename_relation`, `alter_relation` avec `add_attribute`, `drop_attribute`, `rename_attribute`, `alter_attribute`, `add_constraint`, `drop_constraint` |
| Index | `create_index` (`unique`), `drop_index` (`if_exists`) |
| Brut | `raw_definition(text)`, un fragment écrit tel quel, sans paramètre |

Une relation se donne par un nom ou par l’espace de noms d’une `query.relation` sans alias. Un type n’appartient à aucun
dialecte : le traducteur le fait correspondre au sien. `query` vérifie seulement qu’un type est bien formé (une
précision et une longueur positives, une échelle d’au plus la précision) et ne connaît aucun maximum : chaque traducteur
applique les limites de sa base de données et les déclare dans son descripteur. Une définition ne lie rien : un littéral
d’une valeur par défaut ou d’une contrainte `check` est donc un nœud `constant`, jamais un `parameter`, qu’un traducteur
écrit en ligne, échappé (guillemet doublé, barre oblique inverse selon le dialecte, nombre écrit sans dépendre de la
locale). Une constante chaîne est de l’UTF-8 valide, sans NUL, d’au plus 4096 octets (`invalid_constant`). Une valeur par
défaut ou un `check` en `raw` n’a pas de marqueur, et un `??` de son texte est un `?` littéral que le traducteur réduit.
Savoir si une migration s’exécute dans une seule transaction, et ce qu’un dialecte ne peut pas modifier, relève des
traducteurs.

## Évaluateurs

Un évaluateur transforme un arbre en quelque chose qui s’exécute : un traducteur SQL de `hecate.sql`, plus tard un évaluateur qui
travaille sur des listes en mémoire. `query.Evaluator` est l’interface qu’ils implémentent tous
([ADR 0036](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0036-query-evaluators.md)), déclarée comme toute interface du modèle objet :

```lua
local core = require("hecate.core")
local query = require("hecate.query")

local Lists = core.class("Lists", nil, { implements = { query.Evaluator } })
```

| Méthode | Sens |
|---|---|
| `evaluator:name()` | un nom stable, `"postgresql"` ou `"lists"` |
| `evaluator:capabilities()` | ce que l’évaluateur a choisi là où la sémantique de référence laisse le choix |
| `evaluator:supports(kind)` | s’il traite un genre de nœud ; `false` pour un genre qu’il ne connaît pas |
| `evaluator:compile(root, options)` | parcourt l’arbre une fois et renvoie un plan |

`compile` accepte tout nœud de requête, d’instruction ou de définition. Il appelle d’abord `statement:check()` sur une instruction :
un `insert`, un `update` ou un `delete` incomplet lève `incomplete_statement`. Un nœud qu’il ne sait pas traiter lève
`query.UnsupportedNodeError` avec `context.kind` : il n’ignore jamais un nœud.

Un `query.Plan` est une valeur immuable : `plan.parameters` contient les valeurs des nœuds `parameter` dans l’ordre du parcours en
profondeur, de gauche à droite (sous-requêtes comprises, chaque paramètre une fois), et `plan.evaluator` le nom de l’évaluateur.
Une implémentation en dérive pour garder ce qu’il faut pour exécuter le plan, le texte pour SQL. Un plan est compilé une fois et
exécuté plusieurs fois.

Chaque évaluateur renseigne dans `capabilities()` chaque clé de `query.required_capabilities` :

| Clé | Valeurs |
|---|---|
| `collation` | `"binary"` (ordre des octets, jamais la locale) ou `"database"` (la base décide) |
| `like_case_sensitive` | `true`, `false` ou `"database"` |
| `integer_overflow` | `"error"`, `"wrap"` ou `"database"` |

La sémantique de référence est la même pour tous les évaluateurs : une comparaison avec `NULL` est inconnue, une sélection ne
garde un tuple que si le prédicat est vrai, `conjunction`, `disjunction` et `negation` suivent la logique à trois valeurs de SQL,
`is_null` est le seul test de `NULL`, et `like` a le langage de motifs standard (`%`, `_` et un caractère d’échappement). La suite de
conformité `hecate.query.evaluator_conformance` vérifie une implémentation contre elle et contre le contrat ci-dessus (refus d’un
genre non géré, ordre des paramètres, déterminisme, arbre inchangé). Elle est appelée depuis les tests du paquet qui implémente
l’interface :

```lua
local conformance = require("hecate.query.evaluator_conformance")

function T:test_conforms()
  conformance.run(self, MyEvaluator(), { execute = run_a_plan })  -- `execute` seulement pour un évaluateur qui peut exécuter un plan
end
```

Les cas de référence sont des données, `conformance.golden` : un arbre, les tuples qu’il lit et l’`id` des tuples qu’il doit garder.

## Erreurs

Toute erreur a un `context.reason` stable. Les erreurs d’argument sont des `hecate.core.ArgumentError` ; l’erreur d’une
instruction dans le mauvais état est une `hecate.core.StateError`.

| Classe | Levée pour |
|---|---|
| `query.InvalidExpressionError` | un opérande ou un argument qui ne peut pas faire partie d’une expression |
| `query.InvalidNameError` | un nom de relation, d’attribut ou d’alias refusé, ou un attribut inconnu d’un espace de noms fermé |
| `query.QueryStateError` | une source, un `where` ou un `returning` fixé deux fois, `where` avec `all_rows()` (`source_already_set`, `where_already_set`, `returning_already_set`, `conflicting_scope`) |
| `query.UnsupportedNodeError` | un visiteur sans gestionnaire pour un genre de nœud |

Les valeurs de `context.reason` sont listées avec chaque classe d’erreur dans les [codes d’erreur](error-codes.md)
générés. Celles que vous rencontrerez d’abord sont `missing_operand`, `not_a_query`, `arity_mismatch`, `unnamed_input`,
`unknown_qualifier`, `ambiguous_qualifier`, `duplicate_name`, `aggregate_misplaced`, `nested_aggregate` et
`not_grouped`.

## Pour les traducteurs

Un traducteur parcourt l’arbre et écrit l’instruction. Ses outils sont `node.kind`, `node.field_names`,
`node.depth`, `node:children()`, `node:accept(visitor)` et `tostring(node)`, le texte canonique d’un arbre, sans valeur
liée. `children` renvoie les
nœuds parmi les champs, dans l’ordre des champs. Un traducteur numérote les paramètres dans un parcours en profondeur,
de gauche à droite. Une `NodeList` se lit par indice, se mesure avec `#` et est immuable.

Les classes de nœuds sont dans `query.nodes` (`query.nodes.Selection`, `query.nodes.Join`, ...), une table en lecture
seule : utilisez-les avec `hecate.core.is_instance_of` pour reconnaître un nœud. Une classe à laquelle on donne un `kind`,
un `field_names` ou un `depth` est refusée (`reserved_field`) : une table ne peut pas se faire passer pour un nœud d’un
autre genre.

Un traducteur doit mettre entre guillemets tout identifiant qu’il écrit et doubler le guillemet, quelles que soient les
vérifications de noms ci-dessus. Le paquet `sql` a un test de référence avec un nom hostile pour chaque dialecte.

Les genres et leurs champs sont listés dans le
[README du paquet](https://github.com/hecate-framework/hecate/blob/main/packages/query/README.md#node-kinds).

## Voir aussi

- [`hecate.query`](query/index.md) : la référence générée de chaque classe et de chaque fonction.
- [Glossaire](glossary.md#relational-algebra-and-sql) : le vocabulaire de l’algèbre relationnelle.
- [Codes d’erreur](error-codes.md) : chaque classe d’erreur et ses valeurs de `context.reason`.
