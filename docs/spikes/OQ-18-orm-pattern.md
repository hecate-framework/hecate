# Spike OQ-18: Data Mapper or Active Record

Status: **done (time-boxed)**. Owner decision, 2026-12-19: Data Mapper with Unit of Work; ADR 0011 is `Accepted`.

## Question

[ADR 0011](../adr/0011-orm-data-mapper.md) chooses Data Mapper with Unit of Work and Identity Map. Prototype the same
small domain with Data Mapper + Unit of Work and with Active Record, on PostgreSQL, in Lua 5.5, and compare:
readability of user code, testability, performance (allocations, queries issued), fit with the object model and with
transparent concurrency.

## Method

- Domain: `Author` (has many `Book`), `Book` (belongs to `Author`); scenarios S1 to S7 below.
- PostgreSQL 16.15 on Linux x86_64, Lua 5.5.1, `hecate.core` of this checkout (`0.1.0rc8`) for every class.
- **Limit that matters:** the `postgresql`, `sql` and `query` packages do not exist yet. Both prototypes share one
  throwaway connection (`pg.lua`): a `psql` process driven through a FIFO, with client-side quoting of parameters.
  It is a stand-in for the future driver and is not production code (the real driver binds parameters).
  Queries are therefore counted exactly, but the CPU times and allocations cover the **Lua side only** (the
  database time is not in them), on tiny data sets (50 authors, 200 books). Read them as orders of magnitude, not as
  benchmarks; the `bench` scenarios of the phase will measure the real thing.
- The prototypes are about 150 (Data Mapper) and 110 (Active Record) lines, written for this spike with the same level of care and the same
  hand-written SQL; neither uses `hecate.query` yet. Sources, outputs and the re-run command are in
  [`OQ-18/`](OQ-18/) (`lua run.lua`, `lua concurrency.lua` from a directory holding the files, with a database
  `oq18` and a role `spike`).

## Findings

Measured output: [`OQ-18/out-run.txt`](OQ-18/out-run.txt), [`OQ-18/out-concurrency.txt`](OQ-18/out-concurrency.txt).

| Scenario | Data Mapper + Unit of Work | Active Record |
|---|---|---|
| S1 create an author with 3 books, one transaction | 6 statements (`BEGIN`, 4 `INSERT`, `COMMIT`), parents ordered before children by the unit of work | 6 statements, same; the developer writes the transaction and the order |
| S2 50 authors with their books, eager | 2 queries (`with = { "books" }`, generic) | 2 queries, but the eager loader is hand-written per association |
| S2 same, lazy | not prototyped as lazy (see risks) | 51 queries (N+1), silent |
| S3 change 100 books after loading, flush | 100 `UPDATE`, found by comparing with a snapshot; no explicit save; a flush with no change issues no `UPDATE` | 100 `UPDATE`, the developer calls `set` and `save` on each |
| S4 failure in the transaction | rolled back, nothing stored | rolled back, nothing stored |
| S5 `find` of the same row twice | one query, same instance (identity map) | two queries, two distinct instances |
| S6 domain object without a database | construct and use with no connection | construct without one; `save` and `find` fail without the ambient connection |
| S7 two concurrent tasks, one fails | task A: committed. Each unit of work owns the connection lent by the pool | **task A lost**: its work was rolled back by the failure of task B |
| Lua-side cost S2 / S3 (eager / change-and-flush) | 0.74 ms, 312 KiB / 2.8 ms, 391 KiB | 0.69 ms, 306 KiB / 2.6 ms, 362 KiB |

What the table says:

1. **Query counts are the same** for equivalent work. The pattern does not make the database faster; what changes the
   count is eager loading, which both can do, and the identity map (S5), which only the Data Mapper has.
2. **Lua-side cost is the same order** (under 10 percent apart on 50 to 200 rows, within the noise of this setup). The Data
   Mapper pays for the snapshot of each loaded entity (about 8 percent more allocation in S3). This is not a reason
   to choose either.
3. **Concurrency is the decisive finding (S7).** Hecate's runtime suspends transparently at every statement. A
   record that finds its connection through an ambient or global handle shares one session between interleaved tasks,
   and a transaction of one task absorbs the statements of another. The prototype shows it with a module-level
   connection; the repair is to resolve the connection from the reactor ambient context per task (possible, but then
   every `save` depends on hidden state that the caller cannot see) or to pass it everywhere (which removes the
   convenience of Active Record). The Data Mapper has the connection in one explicit object, the unit of work, whose
   life is the transaction and which is `<close>`-able; it fits the structured-concurrency model with no hidden state.
4. **Testability.** Data Mapper entities are plain classes: tests of domain rules need no connection and no fake. An
   Active Record entity can be built without a connection, but it is a database object by inheritance; any test that
   goes through `save`, `find` or an association needs a database or a fake of the ambient one.
5. **Readability.** Active Record is shorter for one entity (`Author({...}):save()`), and the first hour is easier.
   It gets longer when the work grows: ordering of inserts, dirty tracking (`set` here, or a proxy per instance that
   the object model's flat-method design does not favour), eager loading by hand, and no identity (two instances of
   one row can overwrite each other). The Data Mapper has more concepts (unit of work, metadata) but less code in the
   application for multi-entity work.
6. **Fit with the object model.** Both use `core.class` and `finalise` the same way. The Data Mapper keeps entities
   free of inherited persistence methods, so traits and interfaces of the domain stay the user's. Active Record puts a
   base class (`Model`) at the root of every entity, which takes the single inheritance slot of the object model
   ([ADR 0007](../adr/0007-object-model.md)); traits would remain available, but the persistence behaviour is inherited,
   not composed.

## Recommendation

**Keep ADR 0011 as written: Data Mapper with Unit of Work, Identity Map and repositories.** Reasons, in order of
weight: the transparent-concurrency hazard of Active Record (S7); the identity map (S5) and the ordered, single
transaction flush (S1, S3); entities that stay plain classes (S6).
Active Record stays a non-goal of `hecate.orm` (the package README says so). The owner may still want a thin
`hecate.sql` plus `hecate.query` path for simple scripts: it exists anyway and needs no pattern.

Corrections the spike suggests for the specification of the ORM (to record in `data-access.md` once the owner
decides):

- A `flush` with an empty change set must not open a transaction (the prototype issued `BEGIN` and `COMMIT` for
  nothing).
- Lazy loading must resolve through the unit of work that loaded the entity, never through an ambient connection
  (S7), and a detached entity must fail with a clear error instead of querying.
- The unit of work owns exactly one connection from the pool for its life and is a `<close>` resource.

## Remaining risks

- The Lua-side numbers come from a stand-in driver and small data sets; the real cost of the snapshot, the identity
  map and the ordering must be measured with the `postgresql` driver and `hecate.query` (benchmark scenarios of
  Phase 4).
- Lazy loading was not prototyped for the Data Mapper (it needs a proxy or a fallback `__index` on the entity, which
  interacts with `Schema:represent`, see the `orm` item of the roadmap, OQ-99). The N+1 warning of the specification
  is untested.
- Many-to-many associations, composite keys, inheritance mapping and optimistic locking are not covered.
- Only PostgreSQL was used; MySQL, MariaDB and SQLite differ on `RETURNING` (descriptor capability, see
  `data-access.md`), which the unit of work must handle with the descriptor.
