# 0011 — ORM follows Data Mapper + Unit of Work

- **Status:** Accepted
- **Date:** 2026-10-11 (accepted 2026-12-19)
- **Deciders:** project owner, on the report of spike OQ-18
- **Packages:** orm, query, migration
- **Related:** [data-access.md](../architecture/data-access.md), [OQ-18 spike report](../spikes/OQ-18-orm-pattern.md) (resolved)

## Context

Two main patterns (Fowler, PoEAA): Active Record (entities persist themselves) and Data
Mapper (entities are plain objects; a mapper persists them). The owner works with
Symfony/Doctrine and wants a serious object-oriented framework.

## Decision

Data Mapper with Unit of Work, Identity Map and repositories. Entities are classes of
the core object model, unaware of the database. Metadata declares the relation and
attributes. Queries go through `hecate.query` (relational algebra vocabulary).

## Evidence

The spike OQ-18 prototyped the same domain with both patterns on PostgreSQL. Query counts and Lua-side cost were
equivalent. The decisive finding is concurrency: with transparent suspension, an Active Record entity that reaches its
connection through shared state lets one task's failure roll back another task's transaction, while a unit of work owns
the connection of its transaction. The identity map and the ordered single-transaction flush also favour the Data
Mapper. Active Record is a non-goal of `hecate.orm`.

## Consequences

- Testable domain objects; explicit transactions; predictable flushing order.
- A unit of work owns exactly one pooled connection for its life and is `<close>`-able; a flush with no change opens no
  transaction; lazy loading resolves through the unit of work that loaded the entity, never through an ambient connection.
- More concepts than Active Record; documentation must teach them progressively.

## Note (2027-01-01, owner, OQ-206)

`0.2.0`, the first release of `hecate.orm`, has no lazy loading: related data is loaded only when the application asks for
it (`with`, `UnitOfWork:load`; OQ-189). The sentence above about lazy loading applies only if it is ever added.

## Verification

ORM test suite runs against PostgreSQL, MySQL, MariaDB and SQLite in CI.
