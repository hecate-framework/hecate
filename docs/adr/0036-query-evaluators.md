# 0036 — Evaluators: the interface between the query expression tree and what runs it

- **Status:** Proposed
- **Date:** 2026-12-19
- **Deciders:** project owner (proposal of 2026-12-19); to be accepted by the owner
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
  - `evaluator:supports(kind) -> boolean`: whether it handles a node kind (the node-kind table of the `query` README), for a caller that wants to
    choose or to refuse early.
  - `evaluator:compile(root, options) -> Plan`: walks the tree once, from any query, statement or definition node, and returns a
    `Plan`. A node it cannot handle raises `UnsupportedNodeError` with `context.kind`; it never silently ignores a node.
- A `Plan` is an immutable value with `plan.parameters` (the bound values, in the order of the depth-first walk of the tree) and
  whatever the implementation needs to run it. For SQL it is the text and the parameters, sent by a connection of `sql`; for lists
  it is a closure pipeline, run over the sources it is given. Compiling is separate from running so that a plan is reused.
- Semantics every implementation states and tests: the meaning of `NULL` (the node `query.null`) and of the three-valued logic,
  the ordering and the collation of strings, the `LIKE` escape, integer division and overflow. A difference from the SQL standard is
  documented as a capability of the evaluator, never hidden.
- Cost is part of the contract ([ADR 0035](0035-complexity-annotation.md)): `compile` states its complexity in the size of the
  tree, a plan over lists states its complexity per run in the size of its sources. An evaluator over lists is accepted only after a
  benchmark against hand-written loops that states the overhead (OQ-185); it is not built by this ADR.
- This ADR defines the interface and nothing else. `query` gains `hecate.query.Evaluator` and a conformance suite
  (`hecate.query.evaluator_conformance`, to run against any implementation) when the ADR is accepted. The place of the evaluator
  over lists (a submodule of `query`, a package of its own, or `sql`-like layering) is OQ-185.

## Consequences

- Easier: one contract for "turn a tree into something runnable"; SQL dialects and in-memory evaluation are tested by the same suite;
  a caller can ask whether a tree is supported before running it; adding a target (a document store, a cache) does not touch `query`.
- Harder: the interface becomes public API of `query` and must be frozen by the owner with it; the semantics paragraph forces every
  implementation to document its `NULL` and ordering rules.
- To do: the interface and the conformance suite in `query` (after acceptance); `sql` translators declare that they implement it
  (OQ-179 and OQ-180 cover their dialect choices); a spike and a benchmark for the evaluator over lists (OQ-185); the glossary entry
  *evaluator* and *plan*; an update of `data-access.md`.

## Verification

- The conformance suite of `query` runs against every implementation in CI: refusal of an unsupported kind with
  `UnsupportedNodeError`, parameter order equal to the walk order, determinism (the same tree gives the same plan), no mutation of
  the tree.
- `check-boundaries` keeps `query` dependent on `core` only; an evaluator that needs more lives in another package.
