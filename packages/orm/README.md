# `hecate-orm`

> Object-relational mapper: data mapper with unit of work, identity map, associations and repositories.

| | |
|---|---|
| Module | `hecate.orm` |
| Rock | `hecate-orm` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha — delivered in Phase 4: entities, unit of work, repositories, associations and the N+1 detector are tested on the fake driver; the mapper is tested against PostgreSQL, MySQL, MariaDB and SQLite (`tests/integration`, in the `integration` workflow); micro-benchmark `benchmarks/unit-of-work.lua` |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`sql`](../sql), [`query`](../query), [`schema`](../schema), [`log`](../log) |
| Used by | [`examples/crud`](../../examples/crud) |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0004](../../docs/adr/0004-academic-vocabulary.md), [ADR 0007](../../docs/adr/0007-object-model.md), [ADR 0011](../../docs/adr/0011-orm-data-mapper.md) |
| Agent | [`pkg-orm`](../../.claude/agents/pkg-orm.md) |
| Repository | read-only mirror `hecate-framework/hecate-orm`, generated from this directory (ADR 0017) |

## Responsibilities

- entity metadata (relation, attributes, keys, associations)
- unit of work: change tracking, flush ordered by the dependencies of the associations, single transaction
- identity map per unit of work
- repositories
- loading: explicit (`with`, `UnitOfWork:load`), an unloaded association is `nil`; the ORM warns in development when it detects N+1 queries (`load` called for one entity at a time); no transparent lazy loading in 0.1 (OQ-189)
- integration with `schema` for representations

## Non-goals

- Active Record API

## Standards and references

- Fowler, *Patterns of Enterprise Application Architecture* (2002)
- Evans, *Domain-Driven Design* (2003)

## Public API

Guide: [Use the ORM](../../website/user/en/guide/handle-real-traffic/use-orm.md). Examples: `examples/`.

| Name | What it is |
|---|---|
| `orm.entity { types = ... }` | The data type of an attribute that is not a number or string: `boolean`, `date`, `timestamp`, `timestamp_with_time_zone`, `decimal(p, s)`, `uuid`, `array(element)` (PostgreSQL only) of `query.definition.types`. It is read as a Lua boolean (from 0 or 1 on SQLite, MySQL and MariaDB; any other value is refused), `sql.Date`, `sql.Timestamp`, `sql.Decimal`, `sql.Uuid` or a list on every database, only a value of the type is written, and a foreign key declares the type of the key it holds. |
| `orm.Entity` | Interface of a class that declares its mapping with a class-level `entity()`. |
| `orm.entity(declaration)` | Validates a mapping: relation, key, attributes (schemas), generated attributes, associations. |
| `orm.of(class)` | The `Metadata` of an entity class, built at first use and cached. |
| `orm.relation(class)` | The attribute references of the class for `hecate.query` (`orm.relation(Book).title`): closed, an unknown name raises, and typed by `types`. |
| `orm.Metadata` | The validated mapping: `types`, `decode(name, value)`, `bindable(name, value)`, `attribute(name)`, `association(name)`, `key_of`, `is_generated`, `representation()` (object schema of the attributes, none of the associations). |
| `orm.UnitOfWork(pool, options?)` | One business transaction: `add`, `remove`, `attach`, `get`, `state`, `changes`, `commit` (inserts, updates, deletes in one transaction, ordered by the foreign keys of the associations; rollback restores the state), `connection`, `repository`, `close` (`<close>`). Holds the identity map; one lazy pooled connection. |
| `UnitOfWork:load(entities, paths)` | Loads associations (dotted paths such as `"orders.items"`) with one query per association and level. |
| `UnitOfWork:is_loaded(entity, name)` | Whether an association was loaded, an empty one included. |
| N+1 detector | Option `n_plus_one = { threshold?, logger? }` (or `false`) of the unit of work: warning `orm.n_plus_one` once per class and association after `threshold` single-entity loads (default 10). |
| `orm.Repository(uow, class)` | `where`, `all`, `find`, `find_by`, `find_one_by`; options `order`, `limit`, `offset` and `with` (associations to load with the entities). Derive it for custom finders; `uow:repository(Class)` creates it. |
| Associations | Declared in `orm.entity { associations = ... }`: `belongs_to`, `has_one`, `has_many`, `many_to_many` (through a link relation); the target is a class or a function. |

Known limits:

- An association path nests at most 4 levels (`"a.b.c.d"`) and one call takes at most 64 paths; more raises `hecate.core.ArgumentError`.
- Eager loading sends the keys of the whole list in one query, not chunked: more than 10000 keys (the list limit of `hecate.query`), or than the parameter limit of the database, fail. Load large lists in slices.
- Associations are read only: `commit` writes attributes, never a link of a `many_to_many` or the foreign key of an assigned association.
- A `commit` writes inserts before deletes, so it cannot remove an entity and add another with the same key: commit the removal first.
- A timestamp to write or compare has offset 0. Arrays exist in PostgreSQL only. SQLite refuses a decimal of more than 15
  significant digits; MySQL and MariaDB compare a decimal column with a bound value as floating-point numbers. A typed
  value is not converted by `representation()`. An attribute without `types` that holds a table cannot be written.
- No optimistic locking: an `UPDATE` or `DELETE` that matches no row is not reported.
- A query before `commit` can return an entity marked by `remove`.
- A successful `commit` inside an outer transaction that is later rolled back leaves the entities marked managed: discard the unit of work.
- Without `RETURNING`, the only generated value read back is a generated key attribute.
- The mapping is not checked against the database schema at boot (data-access.md: "where possible").
- A cycle of foreign key values in one change set cannot be ordered and fails if the database checks constraints at once.
- `Repository:all()` without `limit` reads every row into the identity map of the unit of work; pass `limit` and `offset` for large relations.

No transparent lazy loading: a class-level `__index` fallback of `hecate.core` does not receive the instance (OQ-189, decided by the owner).

## Tests

`lua tools/run.lua test orm`. The tests of `tests/integration` need a database: `HECATE_POSTGRESQL_URL`, `HECATE_MYSQL_URL`
(MySQL or MariaDB) or `HECATE_SQLITE_URL` (`sqlite:///path/to.db`). They drop and create the relations `orm_it_*`.
Without the variable they are skipped, and they fail when `HECATE_REQUIRE_POSTGRESQL`, `_MYSQL` or `_SQLITE` is 1. The
driver of the database and its native module must be built; the package itself depends on none.

## Layout

```text
src/hecate/orm/init.lua   public entry point (metadata, unit_of_work, loading, repository)
tests/unit/  tests/integration/  tests/support/
examples/    benchmarks/
```
