---
description: The vocabulary of hecate.query, the query builder - the correspondence between relational algebra and SQL, the operators, statements and definitions it builds, NULL, errors and the node kinds a translator reads.
order: 6
---

<!-- Hand-written reference page (not generated): keep it in step with packages/query/README.md and
docs/architecture/data-access.md. -->

# The query builder

`hecate.query` describes database queries as immutable values, in the vocabulary of the relational algebra. It knows no
SQL dialect and no database. This page is the overview of its vocabulary. The signature of every function is in the
generated reference of [`hecate.query`](query/index.md).

## Relational algebra and SQL

Every operator of the query builder is a name of the relational algebra. This table says which SQL clause it becomes
when the package `sql` writes the statement.

| Relational algebra (hecate API) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (also `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

A [selection](glossary.md#relational-algebra-and-sql) is the SQL `WHERE`. A projection is the SQL `SELECT` list. The
words come from Codd's relational algebra (1970), as the [glossary](glossary.md) explains.

## A first query

A relation is a table seen from the program: a name and the names of its attributes (the columns). An operator takes a
query and returns a new one. This example builds a selection, a projection, an ordering and a limit.

<!-- example: packages/query/examples/hecate.query.relation.lua -->
```lua
-- A selection (SQL `WHERE`) and a projection (SQL `SELECT`) build an
-- immutable value; every literal is a bound parameter.
local query = require("hecate.query")

local users = query.relation("users", { "id", "email", "active" })
local q = users
  :selection(users.active:equals(true))
  :projection(users.id, users.email)
  :ordering(users.id:descending())
  :limit(20)

print(q.kind)
-- Prints: limit
local selected = users:selection(users.active:equals(true))
local predicate = selected.predicate --[[@as hecate.query.Comparison]]
print(predicate.right.kind)
-- Prints: parameter
print((predicate.right --[[@as hecate.query.Parameter]]).value)
-- Prints: true

-- Building never changes the receiver: `users` is still the bare relation.
print(users.kind)
-- Prints: relation
```

Two rules follow from this example.

- A builder never changes its receiver. It returns a new node, so a query can be shared and extended safely.
- A literal is never written into a statement. It becomes a `parameter` node, and the translator binds it. A query
  built from user input cannot inject SQL. The only exception is a [database-schema definition](#database-schema-definitions),
  which binds nothing: its literals are `constant` nodes.
- The text of a tree, `tostring(node)`, never prints a bound value: a `parameter` is shown as its type,
  `parameter(<string>)`, because the text ends in logs and error messages. `node:describe({ values = true })` shows the
  values and is meant for tests.
- A name (relation, attribute, alias, database schema, constraint, index) is a non-empty string of valid UTF-8, of at
  most 128 bytes, without control character. Anything else is refused (`invalid_name`). A tree is at most 256 nodes deep
  (`too_deep`) and a list holds at most 10000 items (`too_many_items`).

`relation:attribute(name)` reads any attribute name, including the ones that collide with a member of the relation, such
as `name`. `options.database_schema` of `query.relation` qualifies the relation with a
[database schema](glossary.md#data).

## Operators of a query

A `QueryExpression` is a relation or the result of an operator. These operators build one.

| Operator | Meaning |
|---|---|
| `selection(predicate)` | keep the tuples that satisfy the predicate |
| `projection(...)` | choose the items of the result |
| `ordering(...)` | sort; an outer ordering wins |
| `limit(count)`, `offset(count)` | a non-negative integer |
| `distinct()` | remove duplicates |
| `rename(alias)` | name a relation or a derived table; the alias qualifies its attributes |

## Joins, set operators and grouping

A join combines two inputs. This example joins two relations, groups the result and keeps the groups that pass a
predicate. Nothing is rendered: `hecate.sql` does that.

<!-- example: packages/query/examples/hecate.query.join.lua -->
```lua
-- A join, a grouping and a having: the relational algebra (⋈, γ) in the
-- API of the query builder. Nothing is rendered here; `hecate.sql` does that.
local query = require("hecate.query")

local users = query.relation("users", { "id", "email" })
local orders = query.relation("orders", { "id", "user_id", "total" })

local revenue = users
  :join(orders, orders.user_id:equals(users.id))
  :grouping(users.id)
  :having(query.sum(orders.total):greater_than(100))
  :projection(users.id, query.sum(orders.total):rename("revenue"))

print(revenue.kind)
-- Prints: projection
local having = revenue.input --[[@as hecate.query.Having]]
print(having.kind)
-- Prints: having
local grouping = having.input --[[@as hecate.query.Grouping]]
local join = grouping.input --[[@as hecate.query.Join]]
print(join.join_type)
-- Prints: inner

-- A sub-query is a value: the users that have an order.
local with_orders = users:selection(orders:selection(orders.user_id:equals(users.id)):exists())
print(with_orders.predicate.kind)
-- Prints: exists
```

- **Joins.** `left:join(right, on)` is the inner join. `left_join`, `right_join` and `full_join` take a predicate too.
  `cross_join(right)` takes none.
- **Qualifiers.** The qualifier of an input is its alias, else its name. Two inputs with the same qualifier are refused
  (`ambiguous_qualifier`): rename one, which is how a self-join is written. A condition that reads another qualifier is
  refused (`unknown_qualifier`). An input that is a selection or a projection is refused (`unnamed_input`): `rename`
  it first.
- **Set operators.** `union`, `intersection` and `difference` take two queries of the same arity, checked when both are
  known (`arity_mismatch`). `union_all`, `intersection_all` and `difference_all` keep the duplicates. `query:arity()`
  gives the arity, or `nil` when it is not known.
- **Aggregates.** `query.count(operand?)` (`COUNT(*)` without operand), `count_distinct`, `sum`, `average`, `minimum`
  and `maximum`. An aggregate of an aggregate is refused (`nested_aggregate`). An aggregate in a selection, a join
  condition or a grouping key is refused (`aggregate_misplaced`): use `having` or a projection.
- **Grouping.** `query:grouping(...keys)` is SQL `GROUP BY`. `:having(predicate)` is allowed only on a grouping or a
  having (`not_grouped`).
- **Sub-queries.** `query:scalar()` is a query used as a value with one attribute. `query:exists()` and
  `expression:in_query(q)` are the tests; `negation()` gives `NOT EXISTS` and `NOT IN`.
- **Common table expressions.** `query.common_table(name, definition, options)` and `query.with(definitions, body)`. A
  recursive table declares its attribute names and takes a function that receives its own relation and returns a
  `union` or a `union_all`. Nothing is evaluated.

## Expressions

The builders of an `Expression` are: `equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`,
`greater_than_or_equal`, `is_null`, `is_not_null`, `between(low, high)`, `in_list(items)`, `like(pattern, escape?)`,
`conjunction(...)`, `disjunction(...)`, `negation()`, `plus`, `minus`, `times`, `divided_by`, `modulo`,
`ascending(nulls?)`, `descending(nulls?)` and `rename(name)`. The argument `nulls` is `"first"`, `"last"` or `nil`.

`query.raw(text, parameters?)` is a raw fragment. Every `?` of the text is a bound placeholder, and `??` is a literal
`?` (the translator writes `?`). The text has no NUL (`invalid_text`). The `escape` of `like` is one ASCII character
that is not a control character.

### NULL

Lua `nil` is never an operand: it is an error with the reason `missing_operand`. The NULL of the database is
`query.null`, an expression that can be projected. It is never compared with an operator, because `x = NULL` is never
true. Test it with `is_null()` and `is_not_null()`.

## Data manipulation statements

`query.insert`, `query.update` and `query.delete` build statements. A statement is not a query (`is_statement`, class
`query.Statement`): every place that expects a query refuses it (`not_a_query`).

- `query.insert(relation, attribute_names)`, then `:values(tuple...)` (one array per tuple) or `:from(query)`
  (`INSERT ... SELECT`). The source is set once (`source_already_set`). `query.default` is the SQL `DEFAULT`.
- `query.update(relation, { attribute = value })` and `query.delete(relation)`, then `:where(predicate)` or
  `:all_rows()`. Neither is silent. With neither call, `predicate` is absent
  and `unrestricted` is false, which a translator must refuse. `where` after `all_rows`, and the converse, is
  `conflicting_scope`.
- `:returning(...)` on the three statements, once (`returning_already_set`). The translator checks that the dialect
  has the capability (`RETURNING`, `OUTPUT`). `where`, `all_rows` and `returning` are real methods of each class, with
  their own return type.

Not provided yet: `on_conflict` (upsert), `UPDATE ... FROM`, `DELETE ... USING`, `DEFAULT VALUES` and `WITH` before a
statement.

## Database-schema definitions

The definition API builds nodes that describe a [database schema](glossary.md#data): the relations, constraints
and indexes of a database. They are statements too (`is_definition`, class `query.Definition`) and not queries. The
package `migration` sequences them and `hecate.sql` renders them.

| Group | Functions |
|---|---|
| Portable types, `query.types` | `small_integer`, `integer`, `big_integer`, `text`, `boolean`, `binary`, `date`, `time`, `timestamp`, `timestamp_with_time_zone`, `uuid`, `json`, `decimal(precision, scale?)` (precision 1 to 38), `varchar(length)` (1 to 4000) |
| Attribute | `query.attribute_definition(name, type, { not_null?, default?, identity? })` |
| Constraints | `primary_key`, `unique`, `foreign_key` (actions `no_action`, `restrict`, `cascade`, `set_null`, `set_default`), `check` |
| Relations | `create_relation`, `drop_relation`, `rename_relation`, `alter_relation` with `add_attribute`, `drop_attribute`, `rename_attribute`, `alter_attribute` |
| Indexes | `create_index`, `drop_index` |
| Raw | `raw_definition(text)`, a fragment written as it is, with no parameter |

A type belongs to no dialect: the translator maps it. DDL binds nothing, so a literal of a default or of a check is a
`constant` node, never a `parameter`: a translator writes it inline, escaped (the quote doubled, the backslash as the
dialect needs it, a number in a form that does not depend on the locale). A string constant is valid UTF-8, has no NUL
and has at most 4096 bytes (`invalid_constant`). A `raw` default or check has no placeholder, and a `??` in its text is
a literal `?` that the translator collapses. Whether a migration runs in one transaction, and what a dialect cannot
alter, are the business of the translators.

## Errors

Every error is a `hecate.core.ArgumentError` whose `context.reason` is stable.

| Class | Raised for |
|---|---|
| `query.InvalidExpressionError` | an operand or an argument that cannot take part in an expression |
| `query.InvalidNameError` | a relation, attribute or alias name that is refused |
| `query.UnsupportedNodeError` | a visitor without a handler for a node kind |

The values of `context.reason` are listed with every error class in the generated [error codes](error-codes.md). The
ones you meet first are `missing_operand`, `not_a_query`, `arity_mismatch`, `unnamed_input`, `unknown_qualifier`,
`ambiguous_qualifier`, `duplicate_name`, `aggregate_misplaced`, `nested_aggregate` and `not_grouped`.

## For translators

A translator walks the tree and writes the statement. The tools are `node.kind`, `node.field_names`, `node.depth`, `node:children()`,
`node:accept(visitor)` and `tostring(node)`, the canonical text of a tree, without bound values. `children` returns the nodes among the fields
in the order of the fields. A translator numbers the parameters in a depth-first, left-to-right walk. A `NodeList` is
read by index, measured with `#`, and immutable.

The node classes are in `query.nodes` (`query.nodes.Selection`, `query.nodes.Join`, ...), a read-only table: use them
with `hecate.core.is_instance_of` to recognise a node. A class given a `kind`, a `field_names` or a `depth` in its input
is refused (`reserved_field`), so a table cannot pass for a node of another kind.

A translator must quote every identifier it writes and double the quote character, whatever the check of the names
above. The package `sql` has a hostile-name golden test for each dialect.

The kinds and their fields are listed in the
[README of the package](https://github.com/hecate-framework/hecate/blob/main/packages/query/README.md#node-kinds).

## See also

- [`hecate.query`](query/index.md): the generated reference of every class and function.
- [Glossary](glossary.md#relational-algebra-and-sql): the vocabulary of the relational algebra.
- [Error codes](error-codes.md): every error class and its `context.reason` values.
