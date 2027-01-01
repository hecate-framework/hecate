# 0036 — Evaluators: the interface between the query expression tree and what runs it

- **Status:** Accepted
- **Date:** 2026-12-19 (amended 2026-12-21: the meaning of `plan.parameters`)
- **Deciders:** project owner (proposal and acceptance of 2026-12-19, with `capabilities()` and the reference semantics; amendment of 2026-12-21)
- **Packages:** query, sql, later a package that evaluates over Lua lists
- **Related:** [ADR 0026](0026-query-sql-layering.md), [ADR 0011](0011-orm-data-mapper.md), [ADR 0035](0035-complexity-annotation.md), [data-access.md](../architecture/data-access.md), OQ-183, OQ-185

## Context

[ADR 0026](0026-query-sql-layering.md) makes `query` a dialect-free expression tree and puts the translation to a dialect in
`sql`, and says the translation layer "is an interface whose first implementations are SQL". That interface has no definition:
what a translator receives, what it returns, how it refuses a node it cannot render, and what a caller can learn about it.

The owner observed on 2026-12-19 that the vocabulary of `query` (`selection`, `projection`, `ordering`, `join`, `grouping`)
is just as useful for manipulating lists held in memory, not only for SQL and non-SQL data sources, and asked that this reuse be
set straight through a proper interface; the implementation can wait. A use over lists must be cheap, or it will not be used.

What the tree already offers (`packages/query`): immutable value nodes with `kind`, `field_names`, `children()` and
`accept(visitor)`; parameters are `parameter` nodes in a fixed depth-first order, never interpolated; `UnsupportedNodeError`
exists for a node a consumer cannot handle; a depth cap (256) and item caps keep a tree bounded.

Forces: a second implementation must not change the tree; the semantics of the tree are those of the relational model and of
SQL (three-valued logic around `NULL`, `LIKE`, ordering), so an evaluator over Lua values has to say how it maps them; a
tree is built once and run many times, so work done at compile time is amortised; a list of three items is faster with a plain
loop, so the interface must not impose a cost that only pays on large inputs without saying so.

## Options considered

1. **No shared interface; each consumer walks the tree its own way** (the state of ADR 0026). Consequences: nothing to maintain
   now; an evaluator over lists would be a second, incompatible convention, and tests for "a node is refused" would be written
   once per consumer.
2. **An `Evaluator` interface in `query`, with a `Plan` as its result** (chosen). `query` stays dependent on `core` only. The SQL
   translators of `sql` are its first implementations; an evaluator over lists is another one. Consequences: a small contract to
   keep stable; a conformance suite shared by every implementation.
3. **An evaluator over lists inside `query` itself.** Consequences: no new interface, but `query` stops being a pure description
   of queries and grows an execution engine and its semantic choices.
4. **A separate expression language for lists** (like a `Collection` API, independent of `query`). Consequences: two vocabularies for
   the same operations, against "one framework".

## Decision

- `query` declares the interface `hecate.query.Evaluator` (an object-model interface of `hecate.core`, checked for conformance):
  - `evaluator:name() -> string`: a stable name (`"postgresql"`, `"lists"`).
  - `evaluator:capabilities() -> table`: what the evaluator chose where the reference semantics below leave the choice open
    (`collation`, `like_case_sensitive`, `integer_overflow`, ...); every key is mandatory and its values are documented.
  - `evaluator:supports(kind) -> boolean`: whether it handles a node kind (the node-kind table of the `query` README), for a caller that wants to
    choose or to refuse early.
  - `evaluator:compile(root, options) -> Plan`: walks the tree once, from any query, statement or definition node, and returns a
    `Plan`. A node it cannot handle raises `UnsupportedNodeError` with `context.kind`; it never silently ignores a node.
- A `Plan` is an immutable value with `plan.parameters` (the bound values **in the order in which the evaluator binds them**, documented by each evaluator: a
  dialect whose placeholders are numbered (`$1`) may follow the walk of the tree, a dialect whose placeholders are positional
  (`?`) follows the order of the text, which is not the order of the walk, since a `SELECT` item comes before the `WHERE` while
  the tree visits its input first) and whatever the implementation needs to run it. For SQL it is the text and the parameters, sent by a connection of `sql`; for lists
  it is a closure pipeline, run over the sources it is given. Compiling is separate from running so that a plan is reused.
- **Reference semantics, written once** (in `data-access.md`, owner question of 2026-12-19: "what is your take on stating them in every
  implementation"): stating them per implementation is necessary but not enough, because a caller cannot compare five
  descriptions, so the tree has one meaning and implementations are tested against it.
  - `NULL` is the node `query.null`; a comparison with it is *unknown*; `selection` keeps a tuple only when the predicate is *true*;
    `negation` of unknown is unknown; `conjunction` and `disjunction` follow ISO/IEC 9075 three-valued logic; `is_null` is the only
    test of it. Over Lua lists, an absent or `nil` attribute is `NULL`; `false` and `0` are not.
  - `like` is the standard pattern language (`%`, `_`, one escape character).
  - Where the standard leaves the choice to the implementation, the tree says nothing and the evaluator reports its choice in
    `capabilities()`: string collation (`"binary"`, or `"database"` when the database decides), case sensitivity of `like`, integer
    overflow. A list evaluator uses binary (byte) order, never the locale (Lua's `<` on strings calls `strcoll`).
  - The conformance suite carries golden cases for the reference semantics and fails an implementation whose `capabilities()` omits
    a key. An SQL translator that leaves a point to the database says `"database"`; it does not copy the database's rules.
- Cost is part of the contract ([ADR 0035](0035-complexity-annotation.md)): `compile` states its complexity in the size of the
  tree, a plan over lists states its complexity per run in the size of its sources. An evaluator over lists is accepted only after a
  benchmark against hand-written loops that states the overhead (OQ-185); it is not built by this ADR.
- This ADR defines the interface and nothing else. `query` gains `hecate.query.Evaluator` and a conformance suite
  (`hecate.query.evaluator_conformance`, to run against any implementation, with the golden cases of the reference semantics) when the ADR is accepted. The place of the evaluator
  over lists (a submodule of `query`, a package of its own, or `sql`-like layering) is OQ-185.

## Consequences

- Easier: one contract for "turn a tree into something runnable"; SQL dialects and in-memory evaluation are tested by the same suite;
  a caller can ask whether a tree is supported before running it; adding a target (a document store, a cache) does not touch `query`.
- Harder: the interface becomes public API of `query` and must be frozen by the owner with it; the semantics paragraph forces every
  implementation to document its `NULL` and ordering rules.
- To do: the interface and the conformance suite in `query` (after acceptance); `sql` translators declare that they implement it
  (OQ-179 and OQ-180 cover their dialect choices); a spike and a benchmark for the evaluator over lists (OQ-185); the glossary entry
  *evaluator* and *plan*; an update of `data-access.md`.

## Amendment (2027-01-01, owner, OQ-206)

`supports` takes the feature as well as the node kind: `evaluator:supports(kind, feature) -> boolean` (OQ-187). The Decision
above, which says `supports(kind)`, is read with this signature.

## Verification

- The conformance suite of `query` runs against every implementation in CI: refusal of an unsupported kind with
  `UnsupportedNodeError`, every parameter of the tree bound exactly once (same values, none added or dropped), determinism (the same tree gives the same plan), no mutation of
  the tree.
- `check-boundaries` keeps `query` dependent on `core` only; an evaluator that needs more lives in another package.
