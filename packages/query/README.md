# `hecate-query`

> Query builder using relational-algebra vocabulary (projection, selection, join, rename, union) and the database-schema definition API, independent of any dialect.

| | |
|---|---|
| Module | `hecate.query` |
| Rock | `hecate-query` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress: relations, selection, projection, rename, ordering, limit, offset, distinct and expressions (step 1 of the roadmap item); joins, set operators, aggregates, grouping, sub-queries and common table expressions (step 2); `insert`, `update`, `delete` and `returning` (step 3); the database-schema definition API is specified, not written |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core) |
| Used by | `migration`, `orm`, `sql` |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0004](../../docs/adr/0004-academic-vocabulary.md), [ADR 0011](../../docs/adr/0011-orm-data-mapper.md) |
| Agent | [`pkg-query`](../../.claude/agents/pkg-query.md) |
| Repository | read-only mirror `hecate-framework/hecate-query`, generated from this directory (ADR 0017) |

## Responsibilities

- immutable query values
- the abstract, dialect-free API: expression tree for queries, data manipulation and the database-schema definition (DDL) API used by `migration`
- relational algebra ↔ SQL correspondence table in docs

## Non-goals

- object mapping (see `orm`)
- rendering to a dialect and executing (see `sql`)

## Standards and references

- Codd, relational algebra (1970)
- SQL dialects of PostgreSQL, MySQL/MariaDB, SQLite, SQL Server

## Public API

`local query = require("hecate.query")`. The reference is generated from the annotations. Everything is an immutable value
that knows no dialect and no data source; a builder never changes its receiver, it returns a new node. A literal is never
written into a statement: it becomes a `parameter` node, and a translator (`hecate.sql`) binds it.

| Relational algebra (Hecate API) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (also `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

`selection` is the SQL `WHERE`, `projection` is the SQL `SELECT` list.

- `query.relation(name, attribute_names?, options?)`: a `Relation`. Declared attribute names are fields (`users.id`);
  `relation:attribute(name)` reads any name (also the ones that collide with a member such as `name`). `options.database_schema` qualifies the
  relation. `relation:rename(alias)` is ρ: the alias qualifies its attributes.
- Operators of a `QueryExpression` (a relation or the result of an operator): `selection(predicate)`, `projection(...)`,
  `ordering(...)`, `limit(count)`, `offset(count)`, `distinct()`.
- Join, `left:join(right, on)` (inner), `left_join`, `right_join`, `full_join`, `cross_join(right)` (no predicate). An input is
  a relation, a join or a renamed query; its qualifier is its alias, else its name; two inputs with the same qualifier are
  refused (`ambiguous_qualifier`, rename one: a self-join), a join condition that reads another qualifier is refused
  (`unknown_qualifier`), and so is a join input that is a selection, a projection, ... (`unnamed_input`: `rename` it first).
- Set operators between queries of the same arity (when both are known, `arity_mismatch`; `query:arity()` gives it, or `nil`):
  `union`, `intersection`, `difference` and the variants that keep duplicates `union_all`, `intersection_all`, `difference_all`.
- `query:rename(alias)` of any query gives a derived table (`renamed_query`), read with `renamed:attribute(name)`.
- Aggregates, expressions: `query.count(operand?)` (`COUNT(*)` without operand), `query.count_distinct`, `query.sum`,
  `query.average`, `query.minimum`, `query.maximum`; an aggregate of an aggregate is refused, and an aggregate is refused in a
  `selection`, a join condition and a grouping key (`aggregate_misplaced`: use `having` or a projection).
  `query:grouping(...keys)` (SQL `GROUP BY`), then `:having(predicate)` (only on a grouping or a having: `not_grouped`).
- Sub-queries: `query:scalar()` or `query.scalar(q)` (a query as a value; one attribute), `query:exists()` or `query.exists(q)`,
  `expression:in_query(q)` (`negation()` gives `NOT EXISTS`, `NOT IN`).
- Common table expressions: `query.common_table(name, definition, { attribute_names?, recursive? })` and `query.with(definitions, body)`;
  the body uses the table through `common_table:relation()`. A recursive table declares its attribute names, takes a
  function that receives its own relation and returns a `union` or `union_all`; nothing is evaluated.
- Data manipulation (OQ-175): statements are nodes of kind `insert`, `update`, `delete`; they are not queries (`is_statement`,
  class `query.Statement`) and every place that expects a query (join, set operator, sub-query, `from`, `common_table`, `with`)
  refuses them (`not_a_query`). The target is a relation (`not_a_relation` for a selection, ...); an insert refuses an alias.
  - `query.insert(relation, attribute_names)`, then `:values(row...)` (one array per row, one value per name; literals are
    parameters, `query.null` and `query.default` (SQL `DEFAULT`) allowed; `arity_mismatch`) or `:from(query)` (`INSERT ... SELECT`,
    arity checked when known). The source is set once (`source_already_set`); an insert without source is incomplete, a translator refuses it.
  - `query.update(relation, { attribute = value })` (assignments sorted by name; a value is a literal, an expression over the
    target, `query.null` or `query.default`) and `query.delete(relation)`, then `:where(predicate)` or `:all_rows()`. Neither is
    silent: with neither call, `predicate` is absent and `unrestricted` is false, which a translator must refuse; `where` after
    `all_rows` and the converse are `conflicting_scope`, a second `where` is `where_already_set`.
  - `:returning(...)` on the three (attributes or expressions; `returning_items` field; once; `returning_already_set`). The
    capability (`RETURNING`, `OUTPUT`) is checked by the translator.
  - Every attribute read outside a sub-query is qualified by the target (`unknown_qualifier`); no aggregate (`aggregate_misplaced`);
    a row of values reads no attribute (`attribute_in_values`). New reasons: `not_a_relation`, `aliased_target`.
  - Not in this step: `on_conflict` (upsert), `UPDATE ... FROM`, `DELETE ... USING`, `DEFAULT VALUES`, `WITH` before a statement.
- Builders of an `Expression`: `equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`,
  `greater_than_or_equal`, `is_null`, `is_not_null`, `between(low, high)`, `in_list(items)`, `like(pattern, escape?)`,
  `conjunction(...)`, `disjunction(...)`, `negation()`, `plus`, `minus`, `times`, `divided_by`, `modulo`,
  `ascending(nulls?)`, `descending(nulls?)` (`nulls` is `"first"`, `"last"` or `nil`) and `rename(name)`.
- `query.parameter(value)`, `query.null`, `query.conjunction(...)`, `query.disjunction(...)`, `query.negation(operand)`,
  `query.raw(text, parameters?)`: a raw fragment, every `?` of the text is a bound placeholder (`??` is a literal `?`).
- Errors (all `hecate.core.ArgumentError`, `context.reason` is stable): `query.InvalidExpressionError`,
  `query.InvalidNameError`, `query.UnsupportedNodeError`. New `context.reason` values: `not_a_query`, `arity_mismatch`,
  `unnamed_input`, `unknown_qualifier`, `aggregate_misplaced`, `nested_aggregate`, `not_grouped`, `missing_attribute_names`,
  `invalid_recursion`; `InvalidNameError`: `ambiguous_qualifier`, `duplicate_name` (also for two common tables of a name).
- For translators: `node.kind`, `node.field_names`, `node:children()`, `node:accept(visitor)` and `tostring(node)` (the canonical text of a tree).

### NULL

Lua `nil` is never an operand (it is an error: `missing_operand`). The NULL of the database is `query.null`, an
expression that can be projected; it is never compared with an operator (`x = NULL` is never true), test it with `is_null()` and `is_not_null()`.

### Node kinds

The fields of a kind, in walk order (`children` returns the nodes among them in this order; a translator numbers parameters in a
depth-first, left-to-right walk). A `NodeList` is read by index, measured with `#`, and immutable.

| Node kind | Fields |
|---|---|
| `relation` | `name`, `database_schema?`, `alias?`, `attribute_names` (`NodeList` of strings) |
| `selection` | `input`, `predicate` |
| `projection` | `input`, `items` (`NodeList`, non-empty) |
| `ordering` | `input`, `keys` (`NodeList` of `order_key`, non-empty; an outer ordering wins) |
| `limit`, `offset` | `input`, `count` (non-negative integer) |
| `distinct` | `input` |
| `attribute` | `qualifier` (alias, else relation name), `name` |
| `parameter` | `value` (boolean, finite number or string) |
| `null` | none |
| `comparison` | `operator` (`equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`, `greater_than_or_equal`), `left`, `right` |
| `arithmetic` | `operator` (`plus`, `minus`, `times`, `divided_by`, `modulo`), `left`, `right` |
| `is_null` | `operand`, `negated` |
| `between` | `operand`, `low`, `high` |
| `in_list` | `operand`, `items` (`NodeList`, non-empty) |
| `like` | `operand`, `pattern`, `escape?` |
| `conjunction`, `disjunction` | `operands` (`NodeList`, non-empty) |
| `negation` | `operand` |
| `raw` | `text`, `parameters` (`NodeList` of `parameter`, one per placeholder) |
| `order_key` | `operand`, `direction` (`ascending`, `descending`), `nulls?` (`first`, `last`; `nil`: the dialect's own) |
| `rename` | `operand`, `name` |
| `join` | `join_type` (`inner`, `left`, `right`, `full`, `cross`), `left`, `right`, `on?` (absent for `cross`) |
| `union`, `intersection`, `difference` | `left`, `right`, `all` (boolean: keeps duplicates) |
| `aggregate` | `operator` (`count`, `count_distinct`, `sum`, `average`, `minimum`, `maximum`), `operand?` (absent only for `count()`) |
| `grouping` | `input`, `keys` (`NodeList`, non-empty) |
| `having` | `input` (a `grouping` or a `having`), `predicate` |
| `renamed_query` | `input`, `alias` |
| `scalar_query`, `exists` | `query` |
| `in_query` | `operand`, `query` |
| `common_table` | `name`, `definition`, `recursive`, `attribute_names` (`NodeList` of strings) |
| `with` | `definitions` (`NodeList` of `common_table`, non-empty), `body` |
| `insert` | `relation`, `attribute_names` (`NodeList` of strings, non-empty), `rows?` (`NodeList` of `row`) xor `query?`, `returning_items?` (`NodeList`) |
| `row` | `items` (`NodeList` of value expressions, `null` or `default`) |
| `default` | none (not an expression) |
| `update` | `relation`, `assignments` (`NodeList` of `assignment`, sorted by name), `predicate?`, `unrestricted` (boolean), `returning_items?` |
| `assignment` | `name`, `value` |
| `delete` | `relation`, `predicate?`, `unrestricted` (boolean), `returning_items?` |

## Layout

```text
src/hecate/query/init.lua   public entry point
src/hecate/query/{errors,node,expression,aggregate,query_expression,statement}.lua
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
