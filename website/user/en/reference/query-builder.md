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

`query.relation(name, options)` gives the attributes of a relation (a relation as the program sees it), and
`query.from(relation)` starts a query over it. An operator takes a query and returns a new one. This example builds a
selection, a projection, an ordering and a limit.

<!-- example: packages/query/examples/hecate.query.relation.lua -->
```lua
-- A selection (SQL `WHERE`) and a projection (SQL `SELECT`) build an
-- immutable value; every literal is a bound parameter. `query.relation` gives
-- the attributes of a relation, `query.from` starts the query over it.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local q = query.from(users)
  :selection(users.active:equals(true))
  :projection(users.id, users.email)
  :ordering(users.id:descending())
  :limit(20)

print(q.kind)
-- Prints: limit
local selected = query.from(users):selection(users.active:equals(true))
local predicate = selected.predicate --[[@as hecate.query.Comparison]]
print(predicate.right.kind)
-- Prints: parameter
print((predicate.right --[[@as hecate.query.Parameter]]).value)
-- Prints: true

-- Building never changes the receiver: the relation is still the bare one.
print(query.from(users).kind)
-- Prints: relation

-- A namespace holds only attributes, so no attribute name is refused: `name`,
-- `kind` and `limit` are attributes like any other.
local author = query.relation("author")
print(author.name.name, author.kind.name, author.limit.name)
-- Prints: name	kind	limit

-- With `attribute_names` the namespace is closed: an unknown attribute raises.
local _, err = pcall(function() return users.emial end)
print(err.context.reason)
-- Prints: unknown_attribute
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
  (`too_deep`), a list holds at most 10000 items (`too_many_items`), and a tree counts at most 1,000,000 nodes when a
  node shared by two parents is counted at each place (`too_large`), which bounds every walk of a tree. A refused value (a count, a precision, an
  action, a raw text) is named by its type only (`got a string`), so that no request data reaches a log; a name in a message
  is quoted and cut.

The value that `query.relation` returns is a namespace of attributes and nothing else: reading any string key returns the
attribute of that name (the same value every time), writing raises, and it has no member, method or reserved name. So
`author.name`, `author.kind` and `author.limit` are attributes like any other, and a name that is a Lua keyword is read
with `author["end"]`. It is not a node of the tree: `query.from(namespace)` gives the query over it, and every place that
takes a relation (a join input, the target of a statement, a sub-query) takes the namespace. Reading a key that is not a
string (an integer, for instance) returns `nil`, because an attribute name is always a string.

The options of `query.relation` are `alias` (rename, ρ: it qualifies the attributes), `database_schema` (a
[database schema](glossary.md#data) that qualifies the relation) and `attribute_names`. With `attribute_names` the
namespace is closed: reading an attribute that is not declared raises `InvalidNameError` with the reason
`unknown_attribute`, which lists the declared names. Without it the namespace is open. `query.relation(query, { alias = "x" })`
makes a [derived table](glossary.md#data) of a query; the alias is required (`unnamed_input`).

## Operators of a query

A `QueryExpression` is the query over a relation (`query.from`) or the result of an operator. These operators build one.

| Operator | Meaning |
|---|---|
| `selection(predicate)` | keep the tuples that satisfy the predicate |
| `projection(...)` | choose the items of the result |
| `ordering(...)` | sort; give all the keys to one call, an `ordering` directly on an `ordering` is refused (`ordering_of_ordering`) |
| `limit(count)`, `offset(count)` | a non-negative integer; an `offset` directly on a `limit` is refused (`offset_of_limit`): write `offset(m):limit(n)` |
| `distinct()` | remove duplicates |

A `selection` after a `limit` or a `grouping` is allowed: it filters the result of the query before it. Two consecutive
selections mean `p AND q`: the tree keeps a `selection` whose input is a `selection`, the parameters are numbered `p`
then `q`, and a translator merges them into one `WHERE`. The rename (ρ)
of a relation or of a query is the `alias` option of `query.relation`.

## Joins, set operators and grouping

A join combines two inputs. This example joins two relations, groups the result and keeps the groups that pass a
predicate. Nothing is rendered: `hecate.sql` does that.

<!-- example: packages/query/examples/hecate.query.join.lua -->
```lua
-- A join, a grouping and a having: the relational algebra (⋈, γ) in the
-- API of the query builder. Nothing is rendered here; `hecate.sql` does that.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

local revenue = query.from(users)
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
local with_orders = query.from(users):selection(query.from(orders):selection(orders.user_id:equals(users.id)):exists())
print(with_orders.predicate.kind)
-- Prints: exists

-- A self-join needs an alias: the same relation under another name.
local managers = query.relation("users", { attribute_names = { "id", "email" }, alias = "managers" })
local pairs_of = query.from(users):join(managers, managers.id:equals(users.id))
print((pairs_of.right --[[@as hecate.query.Relation]]).alias)
-- Prints: managers
```

- **Joins.** `left:join(right, on)` is the inner join. `left_join`, `right_join` and `full_join` take a predicate too.
  `cross_join(right)` takes none.
- **Qualifiers.** The qualifier of an input is its alias, else its name. Two inputs with the same qualifier are refused
  (`ambiguous_qualifier`): give one an `alias`, which is how a self-join is written. A condition that reads another
  qualifier is refused (`unknown_qualifier`). An input that is a selection or a projection is refused (`unnamed_input`):
  make it a derived table first, with `query.relation(query, { alias })`.
- **Set operators.** `union`, `intersection` and `difference` take two queries of the same arity, checked when both are
  known (`arity_mismatch`). `union_all`, `intersection_all` and `difference_all` keep the duplicates. `query:arity()`
  gives the arity, or `nil` when it is not known.
- **Aggregates.** `query.count(operand?)` (`COUNT(*)` without operand), `count_distinct`, `sum`, `average`, `minimum`
  and `maximum`. An aggregate of an aggregate is refused (`nested_aggregate`). An aggregate in a selection, a join
  condition or a grouping key is refused (`aggregate_misplaced`): use `having` or a projection.
- **Grouping.** `query:grouping(...keys)` is SQL `GROUP BY`. `:having(predicate)` is allowed only on a grouping or a
  having (`not_grouped`).
- **Sub-queries.** `query:scalar()` is a query used as a value with one attribute. `query:exists()` and
  `expression:in_query(q)` are the tests; `negation()` gives `NOT EXISTS` and `NOT IN`. `scalar`, `exists` and `negation` are
  methods only.
- **Common table expressions.** `query.common_table(name, definition, options)` and `query.with(definitions, body)`. A
  recursive table declares its attribute names and takes a function that receives its own relation and returns a
  `union` or a `union_all`. Nothing is evaluated.

## Expressions

The builders of an `Expression` are: `equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`,
`greater_than_or_equal`, `is_null`, `is_not_null`, `between(low, high)`, `in_list(items)`, `like(pattern, escape?)`,
`conjunction(...)`, `disjunction(...)`, `negation()`, `plus`, `minus`, `times`, `divided_by`, `modulo`,
`ascending(nulls?)`, `descending(nulls?)` and `rename(name)`. The argument `nulls` is `"first"`, `"last"` or `nil`.
`query.conjunction(list)` and `query.disjunction(list)` join a list of predicates (an array or the arguments); the methods
join the receiver and the predicates that follow.

`query.raw(text, parameters?)` is a raw fragment. Every `?` of the text is a bound placeholder, and `??` is a literal
`?` (the translator writes `?`). The text is non-empty, valid UTF-8, without NUL and at most 65536 bytes (`invalid_text`). The text is the
caller's responsibility; the values are always bound. Prefer `conjunction(a, b)` to an array whose last item might be `nil`:
a trailing `nil` of an array is read as its end, and the vararg form refuses every `nil`. The `escape` of `like` is one ASCII character
that is not a control character.

### Typed values and typed attributes

A literal is a boolean, a finite number, a string or a **typed value**: a value object of a class that implements
`query.TypedValue` (`data_type_kind()` names its portable type). `query` defines none; `hecate.sql` does: `sql.Date`,
`sql.Timestamp`, `sql.Decimal`, `sql.Uuid` and `sql.Array`. It is bound as a parameter like any literal. A plain Lua table
is not a literal. A definition writes no typed value inline: a default is a boolean, a number or a string.

The option `attribute_types` of `query.relation` (names to types of `query.definition.types`) gives a namespace **typed**
attributes. A comparison, `between` or `in_list` on an attribute of type `boolean`, `date`, `timestamp`, `decimal`, `uuid` or array
then takes an expression or a typed value of that type (an integer is also a decimal, and only `true` or `false` is a boolean); anything else raises
`InvalidExpressionError` with the reason `type_mismatch`. Other types are not checked. The type is not part of the tree.
`orm.relation(Class)` is such a namespace.

### NULL

Lua `nil` is never an operand: it is an error with the reason `missing_operand`. The NULL of the database is
`query.null`, an expression that can be projected. It is never compared with an operator, because `x = NULL` is never
true. Test it with `is_null()` and `is_not_null()`. This holds on both sides: `query.null:equals(1)` is refused too
(`null_operand`). An order key (`ascending()`, `descending()`) belongs to an `ordering` or an index: no operator applies to it
(`invalid_operand`).

## Data manipulation statements

`query.insert`, `query.update` and `query.delete` build statements. A statement is not a query (`is_statement`, class
`query.Statement`): every place that expects a query refuses it (`not_a_query`; `query.from` takes the result of
`query.relation`, so it gives `not_a_relation`).

- `query.insert(relation, attribute_names)`, then `:values(tuple...)` (one array per tuple) or `:from(query)`
  (`INSERT ... SELECT`). The source is set once (`source_already_set`). `query.default` is the SQL `DEFAULT`. The target
  is the namespace of a relation, without alias.
- `query.update(relation, { attribute = value })` and `query.delete(relation)`, then `:where(predicate)` or
  `:unrestricted()`. Neither is silent. `where` after `unrestricted`, and the converse, is `conflicting_scope`.
- `statement:check()` refuses an incomplete statement: an `insert` without source, an `update` or a `delete` with neither
  `where` nor `unrestricted()` (`incomplete_statement`). **Every translator calls it first.** `where(true)`, or a `where` of boolean
  literals only, restricts nothing and is refused (`constant_predicate`): use `unrestricted()`. When the target is closed
  (`attribute_names`), `insert` and `update` refuse a name it does not declare (`unknown_attribute`).
- `:returning(...)` on the three statements, once (`returning_already_set`). The translator checks that the dialect
  has the capability (`RETURNING`, `OUTPUT`). `where`, `unrestricted` and `returning` are real methods of each class, with
  their own return type.

<!-- example: packages/query/examples/hecate.query.statement.lua -->
```lua
-- Statements change data: insert, update, delete. They are nodes, not
-- queries, and none is silent: an update or a delete says `where` or
-- `unrestricted()`, and `check()` refuses a statement that says neither.
local query = require("hecate.query")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })

local insert = query.insert(users, { "email", "active" })
  :values({ "a@example.org", true }, { "b@example.org", query.default })
  :returning(users.id)
print(insert.kind, #insert.tuples)
-- Prints: insert	2

local update = query.update(users, { active = false })
  :where(users.email:equals("a@example.org"))
print(update.kind, update.predicate.kind)
-- Prints: update	comparison

-- An update with no `where` is not silently unrestricted: it is incomplete.
local _, incomplete = pcall(function() return query.delete(users):check() end)
print(incomplete.context.reason, incomplete.context.missing)
-- Prints: incomplete_statement	where

-- `unrestricted()` says that every tuple is meant.
print(query.delete(users):unrestricted():check().covers_all)
-- Prints: true

-- A boolean literal restricts nothing, so `where(true)` is refused.
local _, constant = pcall(function() return query.delete(users):where(true) end)
print(constant.context.reason)
-- Prints: constant_predicate

-- A closed relation refuses a name it does not declare.
local _, unknown = pcall(function() return query.insert(users, { "emial" }) end)
print(unknown.context.reason)
-- Prints: unknown_attribute
```

Not provided yet: `on_conflict` (upsert), `UPDATE ... FROM`, `DELETE ... USING`, `DEFAULT VALUES` and `WITH` before a
statement.

## Database-schema definitions

The definition API builds nodes that describe a [database schema](glossary.md#data): the relations, constraints
and indexes of a database. They are statements too (`is_definition`, class `query.DefinitionStatement`) and not queries. The
package `migration` sequences them and `hecate.sql` renders them.

All the builders are grouped under `query.definition`. The first argument is the object that is created, dropped or
altered.

| Group | Functions of `query.definition` |
|---|---|
| Portable types, `types` | `small_integer`, `integer`, `big_integer`, `text`, `boolean`, `binary`, `date`, `time`, `timestamp`, `timestamp_with_time_zone`, `uuid`, `json`, `decimal(precision, scale?)`, `varchar(length)`, `array(element)` (PostgreSQL only) |
| Attribute | `attribute_definition(name, type, { not_null?, default?, identity? })` |
| Constraints | `primary_key`, `unique`, `foreign_key` (actions `no_action`, `restrict`, `cascade`, `set_null`, `set_default`), `check` |
| Relations | `create_relation`, `drop_relation` (`if_exists`), `rename_relation`, `alter_relation` with `add_attribute`, `drop_attribute`, `rename_attribute`, `alter_attribute`, `add_constraint`, `drop_constraint` |
| Indexes | `create_index` (`unique`), `drop_index` (`if_exists`) |
| Raw | `raw_definition(text)`, a fragment written as it is, with no parameter |

A relation is given as a name or as the namespace of an unaliased `query.relation`. A type belongs to no dialect: the
translator maps it. `query` checks only that a type is well formed (a positive precision and length, a scale of at most
the precision) and knows no maximum: each translator enforces the limits of its database and reports them in its
descriptor. A definition binds nothing, so a literal of a default or of a check is a
`constant` node, never a `parameter`: a translator writes it inline, escaped (the quote doubled, the backslash as the
dialect needs it, a number in a form that does not depend on the locale). A string constant is valid UTF-8, has no NUL
and has at most 4096 bytes (`invalid_constant`). A `raw` default or check has no placeholder, and a `??` in its text is
a literal `?` that the translator collapses. Whether a migration runs in one transaction, and what a dialect cannot
alter, are the business of the translators.

<!-- example: packages/query/examples/hecate.query.definition.lua -->
```lua
-- The database-schema definition API: the relations, constraints and indexes
-- of a database, as nodes. Nothing is rendered or run here; `hecate.sql`
-- renders them and `hecate.migration` sequences them.
local query = require("hecate.query")

local definition = query.definition
local types = definition.types

local accounts = definition.create_relation("accounts",
  definition.attribute_definition("id", types.big_integer, { identity = true, not_null = true }),
  definition.attribute_definition("owner", types.varchar(80), { not_null = true }),
  definition.attribute_definition("balance", types.decimal(12, 2), { default = 0 }),
  definition.primary_key({ "id" }),
  definition.check(query.relation("accounts").balance:greater_than_or_equal(0)))
print(accounts.kind, #accounts.attributes, #accounts.constraints)
-- Prints: create_relation	3	2

-- A definition binds nothing: the literal of a default is a constant node,
-- written inline by the translator, never a bound parameter.
print(accounts.attributes[3].default.kind)
-- Prints: constant

-- A definition is a statement but not a query.
print(accounts.is_statement, accounts.is_query)
-- Prints: true	nil

-- Only integer types can be an identity.
local _, misuse = pcall(function()
  return definition.attribute_definition("name", types.text, { identity = true })
end)
print(misuse.context.reason)
-- Prints: identity_misuse

-- A constraint that names an attribute that is not defined is refused.
local _, unknown = pcall(function()
  return definition.create_relation("t",
    definition.attribute_definition("id", types.integer), definition.primary_key({ "nope" }))
end)
print(unknown.context.reason)
-- Prints: unknown_attribute
```

## Evaluators

An evaluator turns a tree into something that runs: an SQL translator of `hecate.sql`, later one that works over lists held in
memory. `query.Evaluator` is the interface they all implement ([ADR 0036](https://github.com/hecate-framework/hecate/blob/main/docs/adr/0036-query-evaluators.md)),
declared like any interface of the object model:

```lua
local core = require("hecate.core")
local query = require("hecate.query")

local Lists = core.class("Lists", nil, { implements = { query.Evaluator } })
```

| Method | Meaning |
|---|---|
| `evaluator:name()` | a stable name, `"postgresql"` or `"lists"` |
| `evaluator:capabilities()` | what the evaluator chose where the reference semantics leave the choice open |
| `evaluator:supports(kind, feature?)` | whether it handles a node kind, or a named optional feature of a kind (`query.features`: a `full` join, the `all` of a set operator, a `returning`, a `default` in `values`, `if_exists`, a change of type or nullability of an attribute); `false` for a kind or feature it does not know |
| `evaluator:compile(root, options)` | walks the tree once and returns a plan |

`compile` accepts any query, statement or definition node. It calls `statement:check()` on a statement first, so an incomplete
`insert`, `update` or `delete` raises `incomplete_statement`. A node it cannot handle raises `query.UnsupportedNodeError`
with `context.kind` (and `context.feature` when it handles the kind but refuses one of its features): it never ignores a node.

A `query.Plan` is an immutable value: `plan.parameters` holds the values of the `parameter` nodes, each one once, **in the order
in which the evaluator binds them**, which each evaluator documents: numbered placeholders (`$1`) or an evaluator over lists may
follow the depth-first, left-to-right walk of the tree (sub-queries included), positional placeholders (`?`) follow the order of the text. And `plan.evaluator` the **name** of the
evaluator (a string, the result of `evaluator:name()`). An implementation subclasses it to keep what it needs to run the plan, the text for SQL. A plan is compiled once and
run many times.

<!-- example: packages/query/examples/hecate.query.evaluator.lua -->
```lua
-- An evaluator turns a tree into a plan. This one only collects the bound
-- values; a translator of `hecate.sql` also writes the text. `prepare` checks
-- the root, `walk_all` visits the parameters, sub-queries included.
local core = require("hecate.core")
local query = require("hecate.query")
local interface = require("hecate.query.evaluator_interface")

local Collector = core.class("Collector", nil, { implements = { query.Evaluator } })
function Collector:name() return "collector" end
function Collector:capabilities()
  return { collation = "binary", like_case_sensitive = true, integer_overflow = "error" }
end
local KINDS = {
  relation = true, selection = true, projection = true, attribute = true, parameter = true, comparison = true,
  conjunction = true, in_query = true, delete = true,
}
function Collector:supports(kind, feature) return feature == nil and KINDS[kind] == true end
function Collector:compile(root)
  interface.prepare(root)
  local values = {}
  interface.walk_all(root, function(current)
    if not KINDS[current.kind] then
      error(query.UnsupportedNodeError("collector: unsupported kind " .. current.kind, { context = { kind = current.kind } }))
    end
    if current.kind == "parameter" then
      ---@cast current hecate.query.Parameter
      values[#values + 1] = current.value
    end
  end)
  return query.Plan({ parameters = values, evaluator = self:name() })
end
core.finalise(Collector)

local users = query.relation("users", { attribute_names = { "id", "email" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id" } })
local inner = query.from(orders):selection(orders.id:equals(7)):projection(orders.user_id)
local tree = query.from(users):selection(users.email:equals("a@example.org"):conjunction(users.id:in_query(inner)))

local plan = Collector():compile(tree)
print(plan.evaluator, #plan.parameters, plan.parameters[1], plan.parameters[2])
-- Prints: collector	2	a@example.org	7

-- The same tree gives an equal plan.
print(plan == Collector():compile(tree))
-- Prints: true

-- An incomplete statement is refused before anything else.
local _, err = pcall(function() return Collector():compile(query.delete(users)) end)
print(err.context.reason)
-- Prints: incomplete_statement

-- The conformance suite runs an evaluator against the whole contract, from the
-- tests of its package: `conformance.run(case, Collector(), options)`.
```

Every evaluator reports each key of `query.required_capabilities` in `capabilities()`:

| Key | Values |
|---|---|
| `collation` | `"binary"` (byte order, never the locale) or `"database"` (the database decides) |
| `like_case_sensitive` | `true`, `false` or `"database"` |
| `integer_overflow` | `"error"`, `"wrap"` or `"database"` |

The reference semantics are the same for every evaluator: a comparison with `NULL` is unknown, a selection keeps a tuple only when
the predicate is true, `conjunction`, `disjunction` and `negation` follow the three-valued logic of SQL, `is_null` is the
only test of `NULL`, and `like` has the standard pattern language (`%`, `_` and one escape character). The conformance suite
`hecate.query.evaluator_conformance` checks an implementation against them and against the contract above (refusal of an
unsupported kind, every parameter bound exactly once, determinism, no change of the tree; the order of the walk is an optional
check, `parameter_order = "walk"`). It is called from the tests of the package that
implements the interface:

```lua
local conformance = require("hecate.query.evaluator_conformance")

function T:test_conforms()
  conformance.run(self, MyEvaluator(), { execute = run_a_plan })  -- `execute` only for an evaluator that can run a plan
end
```

The golden cases are data, `conformance.golden`: a tree, the tuples it reads and the `id` of the tuples it must keep.

## Errors

Every error has a stable `context.reason`. The errors of an argument are `hecate.core.ArgumentError`. A builder called on a
statement in a state that does not allow it (`source_already_set`, `where_already_set`, `returning_already_set`,
`conflicting_scope`) raises a `hecate.core.StateError`. An incomplete statement (`incomplete_statement`, raised by
`statement:check()`, which a translator calls on the statement it is handed) is an argument error: the problem is met when
`compile` receives the statement.

| Class | Raised for |
|---|---|
| `query.InvalidExpressionError` | an operand or an argument that cannot take part in an expression, or an incomplete statement (`incomplete_statement`) |
| `query.InvalidNameError` | a relation, attribute or alias name that is refused, a duplicated name, or an unknown attribute (a closed namespace, a statement on a closed relation, a definition that names an attribute it does not define) |
| `query.QueryStateError` | a source, a `where` or a `returning` set twice, `where` with `unrestricted()` (`source_already_set`, `where_already_set`, `returning_already_set`, `conflicting_scope`) |
| `query.UnsupportedNodeError` | a visitor or an evaluator without a handler for a node kind |

The values of `context.reason` are listed with every error class in the generated [error codes](error-codes.md). The
ones you meet first are `missing_operand`, `not_a_query`, `arity_mismatch`, `unnamed_input`, `unknown_qualifier`,
`ambiguous_qualifier`, `duplicate_name`, `aggregate_misplaced`, `nested_aggregate` and `not_grouped`.

## For translators

A translator walks the tree and writes the statement. The tools are `node.kind`, `node.field_names`, `node.depth`, `node:children()`,
`node:accept(visitor)` and `tostring(node)`, the canonical text of a tree, without bound values. `children` returns the nodes among the fields
in the order of the fields. The walk gives the order of the parameters in the tree (depth first, left to right). A `NodeList` is
read by index, measured with `#`, and immutable.

The node classes are in `query.nodes` (`query.nodes.Selection`, `query.nodes.Join`, ...), a read-only table: use them
with `hecate.core.is_instance_of` to recognise a node. A class given a `kind`, a `field_names` or a `depth` in its input
is refused (`reserved_field`), so a table cannot pass for a node of another kind.

A translator must quote every identifier it writes and double the quote character, whatever the check of the names
above. The package `sql` has a hostile-name golden test for each dialect.

The kinds and their fields are listed in the
[README of the package](https://github.com/hecate-framework/hecate/blob/main/packages/query/README.md#node-kinds).

### What a translator must do

- Quote every identifier, with the quote character doubled.
- Write the `like` escape inline and escaped: it is any printable ASCII character, the quote and the backslash included.
- Write an inline constant (a default, a check) with the escaping of the dialect and a number format that does not depend
  on the locale; `-0.0` and `math.mininteger` are valid values.
- Enforce the type limits of its database (`query` checks the form of a type only), and bound the total size of the inline
  text of a definition if it needs to: `query` bounds a raw text to 65536 bytes, not the sum of the texts.
- Call `statement:check()` first, then bind every parameter exactly once and document the order of `plan.parameters`. A dialect
  with numbered placeholders may bind in the order of `walk_all`. A positional (`?`) dialect builds `plan.parameters` in the order
  of the text: the walk gives the order of the tree, and the translator maps each parameter node to its position.
- A plan holds as many parameters as the tree has, up to 1,000,000: the limit of 10000 items of a list does not apply.

### The helpers of an evaluator

`require("hecate.query.evaluator_interface")` is public API for the implementations of `query.Evaluator`:

| Function | Use |
|---|---|
| `prepare(root)` | the first step of `compile`: the root must be a node (`invalid_operand`), and a statement is checked |
| `walk_all(root, visit)` | visits every node depth first, left to right, **sub-queries included**: the walk of the tree order of the parameters |
| `check_capabilities(capabilities)` | whether the table of `capabilities()` is valid, and what is wrong when it is not |

`node.walk` of `hecate.query.node` is the other walk: it **stops at sub-queries**, whose nodes belong to that query. Neither
deduplicates a node that is shared by two parents. The data of the conformance suite are in `hecate.query.evaluator_golden`.

## See also

- [`hecate.query`](query/index.md): the generated reference of every class and function.
- [Glossary](glossary.md#relational-algebra-and-sql): the vocabulary of the relational algebra.
- [Error codes](error-codes.md): every error class and its `context.reason` values.
