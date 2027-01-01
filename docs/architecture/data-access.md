# Data access

Packages: `sql`, `query`, `postgresql`, `mysql`, `sqlite`, `redis`, `migration`, `orm`,
later `mongodb`, `sqlserver`. Status: the Phase 4 packages are implemented (`sql`, `query`, `postgresql`, `mysql`, `sqlite`, `redis`, `migration` and
`orm`; see the package READMEs, and release 0.2.0); `mongodb` and `sqlserver` are Phase 5.

## Driver coverage

| Database | Package | Phase | Implementation |
|---|---|---|---|
| PostgreSQL | `postgresql` | 4 | Rust binding of `tokio-postgres` |
| MySQL, MariaDB | `mysql` | 4 | Rust binding of `sqlx` (one package, dialect detection) |
| SQLite | `sqlite` | 4 | Rust binding of `rusqlite` (bundled SQLite), one worker thread per connection |
| Redis (and compatible: Valkey, KeyDB) | `redis` | 4 | Lua, RESP3 (RESP2 fallback) |
| MongoDB | `mongodb` | 5 | Lua, OP_MSG + BSON codec |
| Microsoft SQL Server | `sqlserver` | 5 | Lua, TDS |
| Others (Cassandra/ScyllaDB, Oracle, ...) | — | later | by demand |

The PostgreSQL, MySQL and MariaDB drivers bind a Rust library in a native module of
their own package ([ADR 0037](../adr/0037-database-drivers-bind-rust-libraries.md));
the other network drivers are written in Lua on top of `hecate.net` (ADR 0014).
Callers suspend transparently in both cases.

## `hecate.sql` — interfaces

Driver-agnostic interfaces (object-model interfaces, checked for conformance):

- `Driver`: connection factory from a URL or table configuration.
- `Connection`: `execute(sql, parameters)`, `query(sql, parameters)` returning a
  result set, `prepare(sql)`, `transaction(fn)`, `close()`; `<close>`-able.
- `Statement`: prepared statement, reusable.
- `Transaction`: `commit`, `rollback`, savepoints (`savepoint(name)`), isolation level,
  read-only flag; nested `transaction(fn)` calls create savepoints.
- `Pool`: bounded connection pool with acquisition deadline, health checks, maximum
  lifetime and idle time; `pool:with(fn)` lends a connection for the duration of `fn`.
- `ResultSet`: iteration over tuples, attribute metadata, affected count, last inserted
  identifier when the database supports it.

Parameters are always bound (never interpolated). The placeholder syntax exposed to
users is uniform (`?` or `:name`, OQ-178) and
translated per driver. The one exception is the database-schema definition (DDL), which
binds nothing: a literal of a default or of a check is a `constant` node that the translator
writes inline, escaped (see "Translation to a dialect").

### Type mapping

Each driver documents a bidirectional mapping between database types and Lua values:
integers (64-bit), floats, decimals (as strings or a `Decimal` value class — never as
floats), booleans, text, binary, dates and timestamps (value classes with time zone),
UUID, JSON, arrays (PostgreSQL), `NULL` (a dedicated sentinel distinct from `nil` in
result tuples).

### Errors

`DatabaseError` subclasses: `ConnectionError`, `IntegrityViolationError`
(unique, foreign key, not null, check), `SerializationFailureError`, `DeadlockDetectedError`,
`SyntaxError`, ... with SQLSTATE and the driver's native code. Like every error class,
each ends with `Error` and its `code` is the full class name (`hecate.sql.IntegrityViolationError`).

### Instrumentation

Every query emits a structured log event (debug severity) and timing metrics; slow-query
threshold configurable (default 1 s); the statement text is written only when debug severity is enabled. The connections of the drivers carry one by default (option `instrumentation`).

### Translation to a dialect

`sql` depends on `query` (not the reverse): it holds the translators from the expression tree
to a dialect (`hecate.sql.dialect.<name>`: PostgreSQL, MySQL, MariaDB, SQLite, SQL Server
later), producing SQL text plus bound parameters. A driver does transport only: it reports a
descriptor (dialect name, server version, capabilities such as `RETURNING`; this is what the
`mysql` dialect detection becomes) and sends final text and parameters, whether the driver is
written in Lua or native. `connection:execute(expression)` selects the translator from the
descriptor, translates, then sends. The translation layer is an interface whose first
implementations are SQL: it is the `hecate.query.Evaluator` interface (`name`, `capabilities`, `supports`, `compile`, which returns an immutable `Plan`
with the bound parameters in walk order), checked by the conformance suite `hecate.query.evaluator_conformance` ([ADR 0036](../adr/0036-query-evaluators.md)); a cross-paradigm query language for Redis or MongoDB is not
promised ([ADR 0026](../adr/0026-query-sql-layering.md), Accepted; OQ-58 resolved).

## `hecate.query` — query builder

Expressions follow relational algebra; see the correspondence table in
[the glossary](../glossary.md#relational-algebra-and-sql).

```lua
-- illustrative
local users = query.relation("users", { attribute_names = { "id", "email", "active", "created_at" } })
local q = query.from(users)
  :selection(users.active:equals(true))
  :projection(users.id, users.email)
  :ordering(users.created_at:descending())
  :limit(20)
```

- `query.relation(name, options)` returns the **attribute namespace** of a relation: a table that holds only attributes
  (`users.id`), with no member, method or reserved name, so `author.name` and `author.kind` are attributes like any other
  (a Lua keyword is read with `users["end"]`). Writing to it raises. It is not a node of the tree: `query.from(users)` gives
  the query over it, and every place that takes a relation (a join input, the target of `insert`, `update` and `delete`, a
  sub-query) takes the namespace. Options: `alias` (rename, ρ), `database_schema`, and `attribute_names`, which closes the
  namespace (an unknown attribute raises `unknown_attribute`; without it the namespace is open). `query.relation(query,
  { alias = "x" })` makes a derived table. The ORM builds the same kind of namespace from its mapping.
- Builds an immutable expression tree that knows no dialect and no data source; `query`
  depends on `core` only. Rendering and execution belong to `sql` (below).
- Supports joins, aggregates, grouping, sub-queries, common table expressions,
  `INSERT`/`UPDATE`/`DELETE` with `RETURNING` where supported.
- A statement is checked once, by `statement:check()`: an `insert` without source, an `update` or a `delete` without `where`
  or `unrestricted()` is refused. Every translator calls it first.
- The database-schema definition API is grouped under `query.definition` (`create_relation`, `alter_relation`,
  `create_index`, `types`, ...). **A definition binds nothing**: its literals are `constant` nodes written inline. `query`
  checks only that a type is well formed; **each translator enforces the type limits of its database** and reports them in
  its descriptor.
- Raw SQL fragments are allowed but must carry bound parameters.
- Safe content: a tree never holds a literal as text. `tostring(node)` shows a bound value as its type only
  (`parameter(<string>)`; `node:describe({ values = true })` is for tests), and a tree is at most 256
  nodes deep and a list at most 10000 items.
- Names are non-empty valid UTF-8 of at most 128 bytes without control character. **A translator
  MUST quote every identifier it writes and double the quote character**; `sql` must have a
  hostile-name golden test per dialect. A translator writes the `constant` nodes of a definition inline
  and escaped (the quote doubled, the backslash as the dialect needs it, numbers in a locale-independent
  form), with a hostile-string golden test too; it collapses `??` to `?` in a `raw` default or check.

### Reference semantics

The expression tree has one meaning, whatever evaluates it ([ADR 0036](../adr/0036-query-evaluators.md)). The golden cases
of `hecate.query.evaluator_conformance` are the executable form of these rules.

- `NULL` is the node `query.null`. A comparison with it is *unknown*; `selection` keeps a tuple only when its predicate is
  *true*; `negation` of unknown is unknown; `conjunction` and `disjunction` follow the three-valued logic of ISO/IEC 9075.
  `is_null` and `is_not_null` are the only tests of it. Over Lua values, an absent or `nil` attribute is `NULL`; `false` and
  `0` are not.
- `like` is the standard pattern language: `%` for any sequence, `_` for one character, and one escape character.
- Where the standard leaves the choice to the implementation, the tree says nothing and the evaluator reports its choice in
  `capabilities()`: `collation` (`"binary"`, or `"database"`), `like_case_sensitive` (`true`, `false` or `"database"`) and
  `integer_overflow` (`"error"`, `"wrap"` or `"database"`). An evaluator over lists uses byte order, never the locale. The
  SQL translators leave all three to the database.

## `hecate.orm` — object-relational mapping

Status: [ADR 0011](../adr/0011-orm-data-mapper.md) (Accepted, 2026-12-19; spike OQ-18). The mapping of an entity is declared by its class-level `entity()` (OQ-173).

- **Data mapper**: entities are ordinary classes; persistence lives in mappers and
  repositories, not in entities.
- **Unit of work**: tracks new, modified and removed entities; `commit` computes the
  change set, orders operations by dependencies, and executes them in one transaction.
  It owns one pooled connection for its life and is `<close>`-able; a commit with an empty change set opens no
  transaction (spike OQ-18).
- **Identity map** per unit of work.
- **Mapping metadata** declared next to the entity class (`relation`, `attribute`,
  associations: `belongs_to`, `has_one`, `has_many`, `many_to_many`), validated at boot
  against the database schema produced by migrations where possible.
- **Loading**: loading is explicit (`with { "orders" }` on a repository, `UnitOfWork:load`), one
  query per association and level; an association that was not loaded is `nil`. There is no
  transparent lazy loading in 0.1: a field read that suspends would hide I/O, and the class
  fallback of `hecate.core` does not receive the instance (OQ-189). The ORM warns when it
  detects an N+1 pattern (`load` called for one entity at a time, again and again), and the
  statements are visible in the debug log (`sql.Instrumentation`, carried by the
  connections). There is no promise of freedom from N+1 by default.
- **Repositories**: generic repository with typed finders; custom repositories derive
  from it.
- Entities can expose their representation schema for HTTP use, but the ORM never
  serialises entities to HTTP implicitly.

An attribute that is not a boolean, a number or a string declares its data type in `entity()` (`types`);
`orm.relation` is typed by it. Arrays exist in PostgreSQL only.

## `hecate.migration`

- Versioned migrations stored in the project (`migrations/`), each with `up` and
  `down`. Identifiers sortable by time.
- Expressed with a database-schema definition API (create relation, add attribute, index,
  constraint) rendered per dialect, plus raw SQL when needed. The API is owned by `query`
  (rendered by the `sql` translators) and only sequenced and recorded by `migration` ([OQ-58](../open-questions.md)).
- Each migration runs in a transaction when the database supports transactional DDL.
- Applied migrations are recorded in a dedicated relation; checksums detect edited
  migrations.
- CLI: `hecate migrate`, `hecate migrate rollback`, `hecate migrate status`,
  `hecate migrate new [<name>]` (the name is optional).
- Later: generation of a migration from the difference between ORM metadata and the
  current database schema.

## Redis and document databases

`redis` is a client (commands, pipelining, publish/subscribe, `MULTI`/`EXEC`), not an ORM; a helper for Lua scripts,
a connection pool, cluster and sentinel are not written yet. `mongodb` provides a client and a document mapper sharing the
unit-of-work vocabulary where it applies.
