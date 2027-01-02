---
description: Faire correspondre des classes à des relations avec hecate.orm - déclarer une entité à côté de sa classe, suivre les changements dans une unité de travail et les écrire en une transaction, lire par des dépôts, charger les associations avec une requête chacune, et être averti du motif N+1.
order: 15
source_hash: 94e4411711669c1b
---

# Utiliser l’ORM

*La bibliothèque a maintenant des auteurs et des livres. Comment travailler avec des objets et non des lignes, sans que les classes apprennent l’existence de la base, et sans une requête par livre ?*

`hecate.orm` est un **mappeur de données** (*data mapper*) : il déplace les données entre vos objets et une base, et les
garde indépendants. Une **entité** (*entity*) est une classe dont les instances ont une identité. Elle porte des données
et des règles, et ne fait jamais référence à une connexion, à une instruction ou à un pool. Le mappeur lit la déclaration
de la correspondance à côté de la classe, et fait le reste avec `hecate.query` et `hecate.sql`. Il n’y a pas d’API
Active Record : une entité n’a pas de méthode `save`.

## Déclarer une entité

Une classe déclare l’interface `orm.Entity`, qui demande une seule fonction de classe, `entity()`, qui renvoie la
correspondance : la relation, la clé, les attributs (chacun un schéma de `hecate.schema`, nommé comme l’attribut de la
relation) et les attributs que la base génère. `orm.of(class)` donne les **métadonnées** validées, construites au premier
usage et mises en cache.

Une association se déclare au même endroit, avec un genre :

| Genre | `foreign_key` nomme des attributs de | Résultat sur l’entité |
|---|---|---|
| `belongs_to` | cette entité (ils portent la clé de la cible) | une entité, ou `nil` |
| `has_one` | la cible (ils portent la clé de cette entité) | une entité, ou `nil` |
| `has_many` | la cible | une liste |
| `many_to_many` | aucun : `through` nomme une relation de liaison qui porte les deux clés | une liste |

La `target` est une classe, ou une fonction qui la renvoie, pour que deux entités puissent se référer l’une à l’autre. La
déclaration est vérifiée contre la cible à la première utilisation de l’association, et un désaccord lève une
`ArgumentError`.

## Déclarer le type d’un attribut

Un nombre et une chaîne ne demandent rien. Un attribut qui porte un booléen, une date, un horodatage, un décimal exact, un
UUID ou un tableau le dit dans `types`, avec les types portables de `query.definition.types` :

| Entrée de `types` | L’attribut porte | Bases |
|---|---|---|
| `types.boolean` | un booléen Lua | toutes |
| `types.date` | `sql.Date` | toutes |
| `types.timestamp`, `types.timestamp_with_time_zone` | `sql.Timestamp` (décalage 0, UTC) | toutes |
| `types.decimal(precision, scale)` | `sql.Decimal` | toutes ; voir les limites ci-dessous |
| `types.uuid` | `sql.Uuid` | toutes |
| `types.array(element)` | une liste, `sql.NULL` pour un élément NULL | PostgreSQL seulement |

<!-- example: packages/orm/examples/hecate.orm.entity.lua -->
```lua
-- The attributes that are not a number or a string declare their type; the
-- fake driver stands in for a real one.
local core = require("hecate.core")
local query = require("hecate.query")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local orm = require("hecate.orm")

local types = query.definition.types
local Invoice = core.class("Invoice", nil, { implements = { orm.Entity } })
function Invoice.entity()
  return orm.entity({
    relation = "invoices",
    key = { "id" },
    attributes = {
      id = schema.integer(), paid = schema.boolean(),
      due = schema.any(), total = schema.any(),
    },
    types = {
      paid = types.boolean, due = types.date, total = types.decimal(12, 2),
    },
  })
end
core.finalise(Invoice)

reactor.run(function()
  local driver = sql.FakeDriver({ dialect = "sqlite" })
  -- SQLite gives a boolean as 0 or 1, a date as text, a `NUMERIC` as a number.
  driver:respond("^SELECT", sql.ResultSet({
    columns = {
      { name = "id" }, { name = "paid" }, { name = "due" }, { name = "total" },
    },
    rows = { { 1, 0, "2027-01-31", 12.5 } },
  }))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local uow <close> = orm.UnitOfWork(pool)

  local due = orm.relation(Invoice).due
  local invoice = uow:repository(Invoice):where(due:less_than(sql.Date(2027, 2, 1)))[1]
  print(invoice.paid, invoice.due, invoice.total)
  -- Prints: false	2027-01-31	12.50
  local _, refused = pcall(due.equals, due, "2027-01-31")
  print((refused --[[@as hecate.core.Error]]).context.reason)
  -- Prints: type_mismatch
end)
```

Le mappeur lit un tel attribut selon son type sur toutes les bases, même là où le pilote donne du texte ou un nombre. Il
n’écrit qu’une valeur du type : une chaîne dans un attribut de date, ou `1` dans un attribut booléen, lève
`ArgumentError`. SQLite, MySQL et MariaDB rendent un booléen sous la forme 0 ou 1, que le mappeur lit `false` ou `true` ;
toute autre valeur est refusée. `orm.relation(Class)`
est typé aussi, si bien qu’un prédicat prend une valeur du type (`invoice.due:less_than(sql.Date(2027, 1, 1))`, et pour
une clé `find(sql.Uuid(texte))`). Une clé étrangère déclare le même type que la clé qu’elle porte. Un attribut binaire est
une chaîne d’octets et ne demande pas de type.

Sans `types`, ce qu’un pilote lit comme un objet (PostgreSQL, MySQL et MariaDB le font) est réécrit tel quel, mais SQLite
lit du texte, et une liste ne peut pas être écrite. Un booléen sans son type reste 0 ou 1 avec SQLite, MySQL et MariaDB, et
en Lua 0 est vrai.

## Suivre les changements dans une unité de travail

Une **unité de travail** (*unit of work*) suit les entités que vous ajoutez, lisez et retirez pendant une transaction
métier. `uow:add(entity)` rend une entité nouvelle, `uow:remove(entity)` la marque pour suppression, et une entité lue
dans la base est gérée : ses valeurs sont copiées en un **instantané**, si bien que `commit` trouve ce qui a changé en
comparant. `commit` écrit les insertions, puis les mises à jour, puis les suppressions, le tout dans une transaction de
la base. Si une instruction échoue, la transaction est annulée, l’erreur est relevée à nouveau, et les entités gardent
l’état qu’elles avaient avant. Un `commit` sans rien à écrire n’ouvre pas de transaction et n’acquiert pas de connexion.
La clé qu’une base génère est relue dans l’entité, depuis `RETURNING` quand le dialecte l’offre, sinon depuis le dernier
identifiant inséré.

L’unité de travail tient aussi une **table d’identités** (*identity map*) : une instance par identité, quel que soit le
nombre de requêtes qui renvoient la ligne. Elle emprunte une connexion au pool à sa première instruction et la rend à
`close` ; déclarez-la avec `<close>` pour qu’elle le fasse toujours. Elle appartient à la tâche du réacteur qui l’a créée :
ne la passez pas à une autre tâche.

<!-- example: packages/orm/examples/hecate.orm.UnitOfWork.lua -->
```lua
-- A unit of work tracks entities and writes the change set in one
-- transaction. The fake driver stands in for a real one.
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local orm = require("hecate.orm")

-- The mapping sits next to the class; the entity knows no database.
local Book = core.class("Book", nil, { implements = { orm.Entity } })
function Book.entity()
  return orm.entity({
    relation = "books",
    key = { "id" },
    generated = { "id" },
    attributes = { id = schema.integer(), title = schema.string() },
  })
end
core.finalise(Book)

reactor.run(function()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond("^INSERT", sql.ResultSet({
    columns = {}, rows = {}, last_insert_id = 7,
  }))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local uow <close> = orm.UnitOfWork(pool)

  local book = uow:add(core.allocate(Book))
  book.title = "Dune"
  print(uow:state(book))
  -- Prints: new

  uow:commit()
  print(book.id, uow:state(book))
  -- Prints: 7	managed
  print(uow:get(Book, 7) == book)
  -- Prints: true

  -- A changed attribute is found by comparing with the snapshot.
  book.title = "Dune Messiah"
  print(#uow:changes().updates)
  -- Prints: 1
  uow:commit()

  local sent = {}
  for _, statement in ipairs(driver.connections[1].statements) do
    sent[#sent + 1] = statement.text
  end
  print(table.concat(sent, "\n"))
  -- Prints: BEGIN
  -- INSERT INTO "books" ("title") VALUES ($1)
  -- COMMIT
  -- BEGIN
  -- UPDATE "books" SET "title" = $1 WHERE "books"."id" = $2
  -- COMMIT
end)
```

Changer un attribut de clé d’une entité suivie est refusé à `commit` par une `StateError` : une clé est une identité.
`uow:changes()` montre ce que `commit` écrirait, sans l’écrire. L’ordre suit les associations déclarées : une entité qui
en désigne une autre de l’ensemble des changements par sa clé étrangère est insérée après elle et supprimée avant elle.
Sinon les insertions gardent l’ordre des `add`, et les suppressions suivent l’ordre inverse. `uow:add` sur une entité
marquée par `uow:remove` annule la suppression.

## Lire par un dépôt

Un **dépôt** (*repository*) donne un accès de type collection aux entités d’une classe, à travers une unité de travail, si
bien que tout ce qu’il lit est suivi et que chaque identité a une seule instance. `uow:repository(Class)` le crée à la
première utilisation.

- `all(options)`, `where(predicate, options)` avec un prédicat construit sur `orm.relation(Class)`, les références aux
  attributs de la classe : un nom que l’entité ne déclare pas lève une erreur dès sa lecture ;
- `find(...)` prend les valeurs de la clé, aucune ne valant `nil`, et répond depuis la table d’identités avant
  d’interroger ;
- `find_by(values, options)` et `find_one_by(values)` comparent des attributs par égalité.

Les options sont `order`, `limit`, `offset` et `with`. Un dépôt sur mesure dérive de `orm.Repository` et ajoute les
questions de votre domaine.

## Charger les associations avec une requête chacune

Le chargement est **explicite**. Un dépôt lit les entités de sa classe, et rien d’autre, tant que vous ne le demandez pas.
`with` nomme les associations à charger avec les entités, et `uow:load(entities, paths)` les charge pour des entités que
vous détenez déjà. Dans les deux cas le mappeur exécute **une requête par association et par niveau**, quel que soit le
nombre d’entités, et écrit le résultat dans l’entité sous le nom de l’association. Un chemin pointé comme
`"books.reviews"` descend d’un niveau à la fois. La table d’identités est respectée : deux livres d’un même auteur
partagent la même instance de `Author`. `uow:is_loaded(entity, name)` dit si une association a été chargée, une
association vide comprise.

<!-- example: packages/orm/examples/hecate.orm.Repository.lua -->
```lua
-- A repository reads entities through a unit of work; `with` loads an
-- association for the whole list in one query, not one per entity.
local core = require("hecate.core")
local schema = require("hecate.schema")
local sql = require("hecate.sql")
local reactor = require("hecate.reactor")
local orm = require("hecate.orm")

local Book
local Author = core.class("Author", nil, { implements = { orm.Entity } })
function Author.entity()
  return orm.entity({
    relation = "authors",
    key = { "id" },
    attributes = { id = schema.integer(), name = schema.string() },
    associations = {
      books = {
        kind = "has_many",
        target = function() return Book end,
        foreign_key = { "author_id" },
      },
    },
  })
end
core.finalise(Author)

Book = core.class("Book", nil, { implements = { orm.Entity } })
function Book.entity()
  return orm.entity({
    relation = "books",
    key = { "id" },
    attributes = { id = schema.integer(), author_id = schema.integer() },
    associations = {
      author = {
        kind = "belongs_to",
        target = Author,
        foreign_key = { "author_id" },
      },
    },
  })
end
core.finalise(Book)

reactor.run(function()
  local driver = sql.FakeDriver({ dialect = "postgresql" })
  driver:respond('FROM "authors"', sql.ResultSet({
    columns = { { name = "id" }, { name = "name" } },
    rows = { { 1, "Herbert" }, { 2, "Le Guin" } },
  }))
  driver:respond('FROM "books"', sql.ResultSet({
    columns = { { name = "id" }, { name = "author_id" } },
    rows = { { 10, 1 }, { 11, 1 }, { 12, 2 } },
  }))
  local pool = sql.Pool({
    driver = driver --[[@as hecate.sql.Driver]],
    url = "fake://",
  })
  local uow <close> = orm.UnitOfWork(pool)

  local authors = uow:repository(Author):all({ with = { "books" } })
  print(#authors[1].books, #authors[2].books)
  -- Prints: 2	1
  print(#driver.connections[1].statements)
  -- Prints: 2
  print(uow:is_loaded(authors[1], "books"))
  -- Prints: true

  -- The identity map gives one instance per row.
  print(authors[1].books[1].id)
  -- Prints: 10

  -- A predicate is built over the attribute references of a class.
  local name = orm.relation(Author).name
  uow:repository(Author):where(name:equals("Herbert"))
  print(driver.connections[1].statements[3].parameters[1])
  -- Prints: Herbert
end)
```

## Être averti du motif N+1

L’erreur classique est de lire une liste, puis de charger une association pour chaque élément : une requête pour la liste
et *N* de plus pour les associations, là où `with` en aurait exécuté deux. L’unité de travail compte les appels de
`uow:load` faits pour une seule entité, par classe et par association. Au seuil (10 par défaut) elle journalise
l’avertissement `orm.n_plus_one` une seule fois, avec l’entité, l’association et une indication. Réglez le seuil, ou le
journal, avec l’option `n_plus_one` de l’unité de travail, ou éteignez le détecteur avec `n_plus_one = false`. Charger
toute une liste en un seul appel ne compte jamais.

Une association ne se charge jamais de façon transparente quand vous la lisez : lire une association non chargée donne
`nil`, et rien ne se charge dans votre dos. Chargez ce qu’il vous faut avec `with` ou `UnitOfWork:load`.

## Ce que le mappeur ne fait pas encore

- `commit` n’écrit que les attributs des entités. Affecter une entité ou une liste à une association n’écrit rien :
  renseignez les attributs de clé étrangère. Les lignes d’une relation de liaison `many_to_many` s’écrivent avec
  `hecate.query`.
- Un tableau n’existe que dans PostgreSQL ; en écrire un ailleurs lève une `TranslationError`.
- Un horodatage à écrire ou à comparer a un décalage de 0 : convertissez-le d’abord en UTC.
- SQLite n’a pas de type décimal exact. Un décimal de plus de 15 chiffres significatifs y est refusé, de même qu’un nombre
  relu qui n’est pas exact à l’échelle déclarée.
- MySQL et MariaDB stockent un décimal exactement, mais comparent une colonne à une valeur liée en virgule flottante : ne
  comptez pas sur une égalité au-delà de 15 chiffres significatifs.
- La représentation d’une entité (ci-dessous) ne convertit pas une valeur typée : donnez à son attribut un schéma qui
  l’accepte, ou construisez la représentation vous-même.
- Un `UPDATE` ou un `DELETE` qui ne touche aucune ligne, parce qu’une autre transaction l’a supprimée, n’est pas signalé :
  il n’y a pas de verrouillage optimiste.
- Tant que `commit` n’a pas eu lieu, une requête peut encore renvoyer une entité marquée par `remove`.
- Un chargement groupé envoie les clés de toute la liste en une seule requête : au-delà de quelques milliers d’entités,
  chargez par tranches.
- Sur une base sans `RETURNING`, la seule valeur générée relue est un attribut de clé généré.

## Montrer une entité à un client

Une association chargée n’est jamais sérialisée implicitement. `orm.of(Class):representation()` renvoie un schéma d’objet
des attributs mappés, sans aucune association, à utiliser comme `schema()` de classe d’une entité qui implémente
`schema.Representable`. Le schéma donne alors les valeurs simples de l’entité, et vous choisissez ce qui sort de votre
code. Pour inclure une association, nommez-la dans votre propre schéma et chargez-la d’abord : non chargée, elle est
omise.

## Une application complète

Le dépôt contient `examples/crud` : des auteurs et des livres derrière une API HTTP, avec ses migrations, ses
transactions et sa pagination. Elle fonctionne telle quelle avec PostgreSQL, MySQL, MariaDB et SQLite, l’URL de la base
choisissant le pilote.

## Tester sans base

Tous les appels ci-dessus fonctionnent avec `sql.FakeDriver`, comme dans les exemples de cette page : le pilote répond les
résultats que vous scriptez et enregistre chaque instruction, si bien qu’un test vérifie les objets et le texte envoyé.
Pour vérifier contre une vraie base, donnez à l’unité de travail un pool dont l’URL nomme un pilote, et utilisez
`sql.fixture.transactional` comme décrit dans [Utiliser SQL](use-sql.md).
