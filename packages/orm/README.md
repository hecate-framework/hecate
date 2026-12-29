# `hecate-orm`

> Object-relational mapper: data mapper with unit of work, identity map, associations and repositories.

| | |
|---|---|
| Module | `hecate.orm` |
| Rock | `hecate-orm` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress — entities, unit of work, repositories, associations and the N+1 detector are implemented and tested on the fake driver; the micro-benchmark `orm/unit-of-work` is written; [`examples/crud`](../../examples/crud) is tested against PostgreSQL, MySQL and MariaDB (SQLite waits for its driver) |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core), [`reactor`](../reactor), [`sql`](../sql), [`query`](../query), [`schema`](../schema), [`log`](../log) |
| Used by | — |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0004](../../docs/adr/0004-academic-vocabulary.md), [ADR 0007](../../docs/adr/0007-object-model.md), [ADR 0011](../../docs/adr/0011-orm-data-mapper.md) |
| Agent | [`pkg-orm`](../../.claude/agents/pkg-orm.md) |
| Repository | read-only mirror `hecate-framework/hecate-orm`, generated from this directory (ADR 0017) |

## Responsibilities

- entity metadata (relation, attributes, keys, associations)
- unit of work: change tracking, ordered flush, single transaction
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
| `orm.Entity` | Interface of a class that declares its mapping with a class-level `entity()`. |
| `orm.entity(declaration)` | Validates a mapping: relation, key, attributes (schemas), generated attributes, associations. |
| `orm.of(class)` | The `Metadata` of an entity class, built at first use and cached. |
| `orm.Metadata` | The validated mapping: `attribute(name)`, `association(name)`, `key_of`, `is_generated`, `representation()` (object schema of the attributes, none of the associations). |
| `orm.UnitOfWork(pool, options?)` | One business transaction: `add`, `remove`, `attach`, `get`, `state`, `changes`, `commit` (inserts, updates, deletes in one transaction, rollback restores the state), `connection`, `repository`, `close` (`<close>`). Holds the identity map; one lazy pooled connection. |
| `UnitOfWork:load(entities, paths)` | Loads associations (dotted paths such as `"orders.items"`) with one query per association and level. |
| `UnitOfWork:is_loaded(entity, name)` | Whether an association was loaded, an empty one included. |
| N+1 detector | Option `n_plus_one = { threshold?, logger? }` (or `false`) of the unit of work: warning `orm.n_plus_one` once per class and association after `threshold` single-entity loads (default 10). |
| `orm.Repository(uow, class)` | `where`, `all`, `find`, `find_by`, `find_one_by`; options `order`, `limit`, `offset` and `with` (associations to load with the entities). Derive it for custom finders; `uow:repository(Class)` creates it. |
| Associations | Declared in `orm.entity { associations = ... }`: `belongs_to`, `has_one`, `has_many`, `many_to_many` (through a link relation); the target is a class or a function. |

Known limits:

- An association path nests at most 4 levels (`"a.b.c.d"`) and one call takes at most 64 paths; more raises `hecate.core.ArgumentError`.
- Eager loading sends the keys of the whole list in one `IN` list, not chunked: a list larger than the parameter limit of the driver fails. Load large lists in slices.
- `Repository:all()` without `limit` reads every row into the identity map of the unit of work; pass `limit` and `offset` for large relations.

No transparent lazy loading: a class-level `__index` fallback of `hecate.core` does not receive the instance (OQ-189, decided by the owner).

## Layout

```text
src/hecate/orm/init.lua   public entry point
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/   (integration tests per real driver: pending)
```
