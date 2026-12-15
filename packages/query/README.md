# `hecate-query`

> Query builder using relational-algebra vocabulary (projection, selection, join, rename, union) and the database-schema definition API, independent of any dialect.

| | |
|---|---|
| Module | `hecate.query` |
| Rock | `hecate-query` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | in progress: relations, selection, projection, rename, ordering, limit, offset, distinct and expressions (step 1 of the roadmap item); joins, aggregates, sub-queries, common table expressions, data manipulation and the database-schema definition API are specified, not written |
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
| `rename` (ρ) | `AS` |

`selection` is the SQL `WHERE`, `projection` is the SQL `SELECT` list. (`join`, `union`, `intersection` and `difference` come with the next steps.)

- `query.relation(name, attribute_names?, options?)`: a `Relation`. Declared attribute names are fields (`users.id`);
  `relation:attribute(name)` reads any name (also the ones that collide with a member such as `name`). `options.database_schema` qualifies the
  relation. `relation:rename(alias)` is ρ: the alias qualifies its attributes.
- Operators of a `QueryExpression` (a relation or the result of an operator): `selection(predicate)`, `projection(...)`,
  `ordering(...)`, `limit(count)`, `offset(count)`, `distinct()`.
- Builders of an `Expression`: `equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`,
  `greater_than_or_equal`, `is_null`, `is_not_null`, `between(low, high)`, `in_list(items)`, `like(pattern, escape?)`,
  `conjunction(...)`, `disjunction(...)`, `negation()`, `plus`, `minus`, `times`, `divided_by`, `modulo`,
  `ascending(nulls?)`, `descending(nulls?)` (`nulls` is `"first"`, `"last"` or `nil`) and `rename(name)`.
- `query.parameter(value)`, `query.null`, `query.conjunction(...)`, `query.disjunction(...)`, `query.negation(operand)`,
  `query.raw(text, parameters?)`: a raw fragment, every `?` of the text is a bound placeholder (`??` is a literal `?`).
- Errors (all `hecate.core.ArgumentError`, `context.reason` is stable): `query.InvalidExpressionError`,
  `query.InvalidNameError`, `query.UnsupportedNodeError`.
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

## Layout

```text
src/hecate/query/init.lua   public entry point
src/hecate/query/{errors,node,expression,query_expression}.lua
tests/unit/  tests/integration/  tests/fixtures/
examples/    benchmarks/
```
