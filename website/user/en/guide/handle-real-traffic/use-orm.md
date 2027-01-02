---
description: Map classes to relations with hecate.orm - declare an entity next to its class, track changes in a unit of work and write them in one transaction, read through repositories, load associations with one query each, and be warned of the N+1 pattern.
order: 15
---

# Use the ORM

*The bookshelf now has authors and books. How do I work with objects, not rows, without the classes learning about the database, and without one query per book?*

`hecate.orm` is a **data mapper**: it moves data between your objects and a database, and keeps them independent. An
**entity** is a class whose instances have an identity. It holds data and rules, and it never refers to a connection, a
statement or a pool. The mapper reads the declaration of the mapping next to the class, and does the rest through
`hecate.query` and `hecate.sql`. There is no Active Record API: an entity has no `save` method.

## Declare an entity

A class declares the interface `orm.Entity`, which asks for one class-level function, `entity()`, returning the mapping:
the relation, the key, the attributes (each one a `hecate.schema` schema, named as the attribute of the relation) and the
attributes the database generates. `orm.of(class)` gives the validated **metadata**, built at first use and cached.

An association is declared in the same place, with a kind:

| Kind | `foreign_key` names attributes of | Result on the entity |
|---|---|---|
| `belongs_to` | this entity (they hold the key of the target) | an entity, or `nil` |
| `has_one` | the target (they hold the key of this entity) | an entity, or `nil` |
| `has_many` | the target | a list |
| `many_to_many` | none: `through` names a link relation with both keys | a list |

The `target` is a class, or a function returning it, so that two entities can refer to each other. The declaration is
checked against the target the first time the association is used, and a mismatch raises an `ArgumentError`.

## Declare the type of an attribute

A number and a string need nothing. An attribute that holds a boolean, a date, a timestamp, an exact decimal, a UUID or an
array says so in `types`, with the portable types of `query.definition.types`:

| `types` entry | The attribute holds | Databases |
|---|---|---|
| `types.boolean` | a Lua boolean | all |
| `types.date` | `sql.Date` | all |
| `types.timestamp`, `types.timestamp_with_time_zone` | `sql.Timestamp` (offset 0, UTC) | all |
| `types.decimal(precision, scale)` | `sql.Decimal` | all; see the limits below |
| `types.uuid` | `sql.Uuid` | all |
| `types.array(element)` | a list, `sql.NULL` for a NULL element | PostgreSQL only |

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

The mapper reads such an attribute as its type on every database, even where the driver gives text or a number. It writes
only a value of the type: a string in a date attribute, or `1` in a boolean one, raises `ArgumentError`. SQLite, MySQL and
MariaDB give a boolean back as 0 or 1, which the mapper reads as `false` or `true`; any other value is refused. `orm.relation(Class)` is typed
too, so that a predicate takes a value of the type (`invoice.due:less_than(sql.Date(2027, 1, 1))`, and for a key
`find(sql.Uuid(text))`). A foreign key declares the same type as the key it holds. A binary attribute is a string of bytes
and needs no type.

Without `types`, what a driver reads as an object (PostgreSQL, MySQL and MariaDB do) is written back as it is, but SQLite
reads text, and a list cannot be written. A boolean without its type stays 0 or 1 on SQLite, MySQL and MariaDB, and in Lua
0 is true.

## Track changes in a unit of work

A **unit of work** tracks the entities you add, read and remove during one business transaction. `uow:add(entity)` makes
an entity new, `uow:remove(entity)` marks it for deletion, and an entity read from the database is managed: its values
are copied as a **snapshot**, so `commit` finds what changed by comparing. `commit` writes the inserts, then the updates,
then the deletes, all in one database transaction. If a statement fails, the transaction is rolled back, the error is
raised again, and the entities keep the state they had before. A commit with nothing to write opens no transaction and
acquires no connection. The key a database generates is read back into the entity, from `RETURNING` when the dialect has
it, else from the last inserted identifier.

The unit of work also holds an **identity map**: one instance per identity, whatever the number of queries that return
the row. It borrows one connection from the pool at its first statement and gives it back on `close`; declare it with
`<close>` so that it always does. It belongs to the reactor task that created it: do not hand it to another task.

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

Changing a key attribute of a tracked entity is refused at `commit` with a `StateError`: a key is an identity.
`uow:changes()` shows what `commit` would write, without writing it. The order follows the declared associations: an
entity that refers to another one of the change set by its foreign key is inserted after it and deleted before it.
Otherwise inserts keep the order of `add`, and deletes run in the reverse order. `uow:add` on an entity marked by
`uow:remove` cancels the removal.

## Read through a repository

A **repository** gives collection-like access to the entities of one class, through a unit of work, so that everything it
reads is tracked and every identity has one instance. `uow:repository(Class)` creates it at first use.

- `all(options)`, `where(predicate, options)` with a predicate built over `orm.relation(Class)`, the attribute
  references of the class: a name the entity does not declare raises as soon as it is read;
- `find(...)` takes the key values, none of them `nil`, and answers from the identity map before it queries;
- `find_by(values, options)` and `find_one_by(values)` compare attributes for equality.

The options are `order`, `limit`, `offset` and `with`. A custom repository derives from `orm.Repository` and adds the
questions of your domain.

## Load associations with one query each

Loading is **explicit**. A repository reads the entities of its class, and nothing else, until you ask. `with` names the
associations to load with the entities, and `uow:load(entities, paths)` loads them for entities you already hold. Either
way the mapper runs **one query per association and per level**, whatever the number of entities, and writes the result in
the entity under the name of the association. A dotted path such as `"books.reviews"` goes down one level at a time. The
identity map is respected: two books of one author share the same `Author` instance. `uow:is_loaded(entity, name)` tells
whether an association was loaded, an empty one included.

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

## Be warned of the N+1 pattern

The classic mistake is to read a list, then to load an association for each element: one query for the list and *N* more
for the associations, where `with` would have run two. The unit of work counts the calls of `uow:load` made for a single
entity, per class and association. At the threshold (10 by default) it logs the warning `orm.n_plus_one` once, with the
entity, the association and a hint. Set the threshold, or the logger, with the option `n_plus_one` of the unit of work, or
turn the detector off with `n_plus_one = false`. Loading a whole list in one call never counts.

An association is never loaded transparently when you read it: reading one that was not loaded gives `nil`, and nothing
loads behind your back. Load what you need with `with` or `UnitOfWork:load`.

## What the mapper does not do yet

- `commit` writes the attributes of the entities only. Assigning an entity or a list to an association writes nothing:
  set the foreign key attributes. The rows of a `many_to_many` link relation are written with `hecate.query`.
- An array exists in PostgreSQL only; writing one elsewhere raises a `TranslationError`.
- A timestamp to write or to compare has offset 0: convert it to UTC first.
- SQLite has no exact decimal type. A decimal of more than 15 significant digits is refused there, and so is a number
  read back that is not exact at the declared scale.
- MySQL and MariaDB store a decimal exactly, but compare a column with a bound value as floating-point numbers: do not
  rely on equality beyond 15 significant digits.
- The representation of an entity (below) does not convert a typed value: give its attribute a schema that accepts it,
  or build the representation yourself.
- An `UPDATE` or a `DELETE` that matches no row, because another transaction deleted it, is not reported: there is no
  optimistic locking.
- Until the `commit`, a query can still return an entity marked by `remove`.
- An eager load sends the keys of the whole list in one query: load more than a few thousand entities in slices.
- On a database without `RETURNING`, the only generated value read back is a generated key attribute.

## Show an entity to a client

A loaded association is never serialised implicitly. `orm.of(Class):representation()` returns an object schema of the
mapped attributes, none of the associations, to use as the class-level `schema()` of an entity that implements
`schema.Representable`. The schema then gives the plain values of the entity, and you choose what leaves your code. To
include an association, name it in your own schema and load it first: one that was not loaded is omitted.

## A complete application

The repository holds `examples/crud`: authors and books behind an HTTP API, with its migrations, its transactions and
pagination. It runs unchanged on PostgreSQL, MySQL, MariaDB and SQLite, chosen by the URL of the database.

## Test without a database

Every call above works with `sql.FakeDriver`, as in the examples of this page: the driver answers the results you script
and records each statement, so a test checks both the objects and the text that was sent. To check against a real
database, give the unit of work a pool whose URL names a driver, and use `sql.fixture.transactional` as described in
[Use SQL](use-sql.md).
