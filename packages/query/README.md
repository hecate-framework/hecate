# `hecate-query`

> Query builder using relational-algebra vocabulary (projection, selection, join, rename, union) and the database-schema definition API, independent of any dialect.

| | |
|---|---|
| Module | `hecate.query` |
| Rock | `hecate-query` |
| Layer | Data |
| Roadmap phase | 4 |
| Status | alpha, delivered in Phase 4: relations, selection, projection, rename, ordering, limit, offset, distinct and expressions; joins, set operators, aggregates, grouping, sub-queries and common table expressions; `insert`, `update`, `delete` and `returning`; the database-schema definition API, grouped under `query.definition`: portable types, `create_relation` with constraints, `alter_relation` (attributes and constraints), indexes and raw definitions; attribute namespaces separate from the tree node, `statement:check()` and `QueryStateError` (owner decisions of 2026-12-20); the `Evaluator` interface, `Plan` and the conformance suite of evaluators (ADR 0036) |
| Lua | 5.5 (`lua >= 5.5, < 5.6`) |
| Depends on | [`core`](../core) |
| Used by | `migration`, `orm`, `sql` |
| Native code | none |
| Specification | [data-access.md](../../docs/architecture/data-access.md) |
| Decisions | [ADR 0004](../../docs/adr/0004-academic-vocabulary.md), [ADR 0011](../../docs/adr/0011-orm-data-mapper.md), [ADR 0026](../../docs/adr/0026-query-sql-layering.md), [ADR 0036](../../docs/adr/0036-query-evaluators.md) |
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
written into a statement: it becomes a `parameter` node, and a translator (`hecate.sql`) binds it. The one exception is the
database-schema definition, which binds nothing: its literals are `constant` nodes (see "Constants of a definition").

A literal is a boolean, a finite number, a string or a **typed value**: an instance of a value class that implements
`query.TypedValue` (`data_type_kind()`); `hecate.sql` provides them (dates, timestamps, decimals, UUIDs, arrays). The
option `attribute_types` of `query.relation` (names to `query.definition.types` values) types the attributes of a
namespace: a comparison, `between` or `in_list` on a `boolean`, `date`, `timestamp`, `decimal`, `uuid` or array attribute refuses a
literal of another type (`type_mismatch`; an integer is a decimal, only `true` and `false` are booleans). The tree does not hold the type.
`query.definition.types.array(element)` is the array type.

| Relational algebra (Hecate API) | SQL |
|---|---|
| `projection` | `SELECT a, b` |
| `selection` (also `restriction`) | `WHERE ...` |
| `join` (⋈) | `JOIN ... ON ...` |
| `rename` (ρ) | `AS` |
| `union`, `intersection`, `difference` | `UNION`, `INTERSECT`, `EXCEPT` |
| `grouping` (γ), `having` | `GROUP BY`, `HAVING` |

`selection` is the SQL `WHERE`, `projection` is the SQL `SELECT` list.

- Names: a name (relation, attribute, alias, database schema, constraint, index) is a non-empty string of valid UTF-8, of at
  most 128 bytes, without control character (below 0x20, 0x7F, so no NUL and no line break): anything else is
  `InvalidNameError` `invalid_name`, at every entry point, and the message never echoes an over-long name. **Translators MUST
  quote every identifier they write and double the quote character** (`"` or `` ` `` or `]`, as the dialect needs): the
  check keeps hostile bytes out of a tree, it does not make a name safe to paste. `sql` must have a hostile-name golden
  test for each dialect.
- Arrays: an array argument (`in_list` items, name lists, `create_index` keys, `raw` parameters, tuples, `with` definitions) is
  read whole or refused, never truncated: a hole (`{ 1, nil, 3 }`) or a key that is not a position is `missing_operand`
  (`node.sequence_length`); so is a `nil` among the values of a vararg (`conjunction`, `projection`, `values`, `create_relation`,
  `alter_relation`, ...; `node.argument_count`). A NULL is `query.null`. A **trailing** `nil` of an array (`{ "a", "b", nil }`) is read
  as the end of the array, not as a hole: Lua cannot tell them apart. Prefer the vararg form, `conjunction(a, b)`, which refuses
  every `nil`, the last one included.
- Options: every builder that takes an `options` table (`relation`, `common_table`, the definitions) refuses a key it does not
  know (`unknown_option`, `context.option`).
- `query.relation(name, options?)` returns the **attribute namespace** of a relation: a table that holds only attributes.
  Reading any string key returns the attribute of that name (cached: the same value every time), writing raises
  (`hecate.core.ConformanceError`), and it has no member, method or reserved name, so `author.name`, `author.kind`,
  `author.alias`, `author.limit` and `author.selection` are all attributes; a Lua keyword is read with `author["end"]`. It is not
  a node: the tree node behind it is found through a private weak table (`hecate.query.node.namespace_node`, for the package
  only), and `query.from(namespace)` returns the query over it. Reading a key that is not a string (an integer, a table, a
  boolean) returns `nil` and never raises, because an attribute name is always a string; a debugger that probes an integer key
  must not fail. Its metatable is hidden (`getmetatable(namespace)` is `false`, `setmetatable` raises). The proxy is built in
  `hecate.query.namespace`, the one file of the package that sets a metatable (exemption of `check-boundaries`, OQ-48). Options: `alias` (rename, ρ: it qualifies the attributes),
  `database_schema`, `attribute_names` (when given the namespace is **closed**: an attribute that is not declared raises
  `InvalidNameError` `unknown_attribute`, which lists the declared names; without it the namespace is open). The qualifier of
  an attribute is the alias, else the name. A name that is not a valid name is `invalid_name` also when it is read.
  `query.relation(query, { alias = "x" })` makes a **derived table**: the alias is required (`InvalidExpressionError`
  `unnamed_input`), its attributes keep the names the query gives, and `attribute_names` may close it. The node class of a relation
  stays internal (`query.nodes.Relation`, kind `relation`); every place that took a relation node (join inputs, the target of
  `insert`, `update` and `delete`, `common_table` and `with`, `in_query`, the source of `from`, set operators) takes the namespace; the
  definition builders take a namespace or a plain name.
- Operators of a `QueryExpression` (the query that `query.from` gives, or the result of an operator): `selection(predicate)`,
  `projection(...)`, `ordering(...)`, `limit(count)`, `offset(count)`, `distinct()`. An `ordering` applied directly on an
  `ordering` is refused (`ordering_of_ordering`: give all the keys to one `ordering(...)` call) and so is an `offset` directly on a
  `limit` (`offset_of_limit`: write `offset(m):limit(n)`); there is no "outer ordering wins". A `selection` after a `limit` or a
  `grouping` is allowed. **Two consecutive selections mean `p AND q`**: `relation:selection(p):selection(q)` is a `selection` whose input
  is a `selection` (the tree keeps both, and the parameters are numbered `p` then `q`); a translator merges them into one
  `WHERE p AND q` when the dialect needs it.
- Join, `left:join(right, on)` (inner), `left_join`, `right_join`, `full_join`, `cross_join(right)` (no predicate). An input is
  a relation namespace (also a derived table) or a join; its qualifier is its alias, else its name; two inputs with the same
  qualifier are refused (`ambiguous_qualifier`: give one an `alias`, which is a self-join), a join condition that reads another
  qualifier is refused (`unknown_qualifier`), and so is a join input that is a selection, a projection, ... (`unnamed_input`: make
  it a derived table with `query.relation(query, { alias })`).
- Set operators between queries of the same arity (when both are known, `arity_mismatch`; `query:arity()` gives it, or `nil`):
  `union`, `intersection`, `difference` and the variants that keep duplicates `union_all`, `intersection_all`, `difference_all`.
- Aggregates, expressions: `query.count(operand?)` (`COUNT(*)` without operand), `query.count_distinct`, `query.sum`,
  `query.average`, `query.minimum`, `query.maximum`; an aggregate of an aggregate is refused, and an aggregate is refused in a
  `selection`, a join condition and a grouping key (`aggregate_misplaced`: use `having` or a projection).
  `query:grouping(...keys)` (SQL `GROUP BY`), then `:having(predicate)` (only on a grouping or a having: `not_grouped`).
- Sub-queries: `query:scalar()` (a query as a value; one attribute), `query:exists()`, `expression:in_query(q)` (`negation()` gives
  `NOT EXISTS`, `NOT IN`). `scalar`, `exists` and `negation` are methods only; there is no `query.scalar`, `query.exists` or
  `query.negation`.
- Common table expressions: `query.common_table(name, definition, { attribute_names?, recursive? })` and `query.with(definitions, body)`;
  the body uses the table through `common_table:relation()`, which returns a namespace. A recursive table declares its attribute names, takes a
  function that receives its own relation and returns a `union` or `union_all`; nothing is evaluated.
- Safe text and limits. `tostring(node)` is one line (control characters are written `\xNN`) and never prints a bound value:
  a `parameter` or a `constant` is shown as its type, `parameter(<string>)`, because the text ends in logs and messages.
  `node:describe({ values = true })` shows the values and is for tests only. The text is written by plain recursion bounded
  by the depth of the tree and by a size cap (`...`). A tree is at most 256 nodes deep (`node.depth`, computed when the node is
  built; `InvalidExpressionError` `too_deep`), a list holds at most 10000 items (`too_many_items`), and a tree counts at most
  1,000,000 nodes when a node shared by two parents is counted at each place (`node.weight`, computed when the node is built:
  `p = p:conjunction(p)` repeated doubles it; `too_large`). That bounds every walk of the package and of a translator
  (`walk`, `find_kind`, `walk_all`) without deduplicating shared nodes, which the numbering of the parameters needs. A tree is never
  walked by recursion in the package (`walk` and `find_kind` use a stack). A refused **value** (a count, a precision,
  a length, an action, a NULL placement, a `like` escape, a raw text) is named by its type only (`got a string`), never quoted:
  it often comes from a request and an error ends in logs (CWE-532). A message or a context that shows a **name** or a key
  (`node.show`) quotes a string and cuts it at 32 bytes. The bound values of a plan are not
  limited to the 10000 items of a list: their bound is the size of a tree, 1,000,000 (a batch insert binds tuples times attributes).
- Node classes: `query.nodes.Selection`, `query.nodes.Join`, `query.nodes.Insert`, ... (read-only table) recognise a node with
  `hecate.core.is_instance_of(value, query.nodes.Selection)`; `node.kind` says the same. A node class given `kind`,
  `field_names`, `depth`, `is_query`, ... in its input raises `reserved_field`, so a table cannot pass for a node of another
  kind. A class called directly does not validate its fields: build nodes with the builders.
- Data manipulation (OQ-175): statements are nodes of kind `insert`, `update`, `delete`; they are not queries (`is_statement`,
  class `query.Statement`) and every place that expects a query (join, set operator, sub-query, `from`, `common_table`, `with`)
  refuses them (`not_a_query`): the join, the set operators, `in_query`, `Insert:from`, `common_table` and `with`. `query.from` is the
  exception: it takes the result of `query.relation`, so a statement (or any node) given to it is `not_a_relation`. The target is
  the namespace of a relation (`not_a_relation` for anything else, a derived table included); an insert refuses an alias. When the
  target is closed (`attribute_names`), `insert` and `update` refuse a name it does not declare (`InvalidNameError` `unknown_attribute`).
  - `query.insert(relation, attribute_names)`, then `:values(tuple...)` (one array per tuple, one value per name; literals are
    parameters, `query.null` and `query.default` (SQL `DEFAULT`) allowed; `arity_mismatch`) or `:from(query)` (`INSERT ... SELECT`,
    arity checked when known). The source is set once (`source_already_set`).
  - `query.update(relation, { attribute = value })` (assignments sorted by name; a value is a literal, an expression over the
    target, `query.null` or `query.default`) and `query.delete(relation)`, then `:where(predicate)` or `:unrestricted()`. Neither is
    silent: with neither call, `predicate` is absent and `covers_all` is false; `where` after
    `unrestricted` and the converse are `conflicting_scope`, a second `where` is `where_already_set`. A `where` whose predicate is a boolean
    literal (`where(true)`, or a `conjunction` or `disjunction` of boolean literals only) reads no tuple and restricts nothing: it is
    refused (`constant_predicate`, "use unrestricted() to cover every tuple"). The rule is shallow: it does not look deeper.
  - **`statement:check()`**: raises `InvalidExpressionError` `incomplete_statement` (`context.missing` is `source` or `where`) when
    an `insert` has no source or an `update` or `delete` has neither `where` nor `unrestricted()`, and returns the statement
    otherwise; it is a no-op that returns the statement for a definition. **Every translator calls it first**, and the conformance
    suite of the translators verifies that.
  - `:returning(...)` on the three (attributes or expressions; `returning_items` field; once; `returning_already_set`). The
    capability (`RETURNING`, `OUTPUT`) is checked by the translator. `where`, `unrestricted` and `returning` are methods of
    each class (`Update:where`, `Delete:where`, `Insert:returning`, ...) with their own return type.
  - Every attribute read outside a sub-query is qualified by the target (`unknown_qualifier`); no aggregate (`aggregate_misplaced`);
    a tuple of values reads no attribute (`attribute_in_values`). New reasons: `not_a_relation`, `aliased_target`.
  - The state errors (`source_already_set`, `where_already_set`, `returning_already_set`, `conflicting_scope`) are
    `hecate.query.QueryStateError`, a `hecate.core.StateError`: the arguments are valid, the statement is not in a state that allows the call.
  - Not in this step: `on_conflict` (upsert), `UPDATE ... FROM`, `DELETE ... USING`, `DEFAULT VALUES`, `WITH` before a statement.
- Database-schema definition (the API is owned by `query`, rendered by `hecate.sql`, sequenced by `migration`). **All the builders
  are grouped under `query.definition`** (`query.definition.create_relation`, ...); none is at the top level. The first argument of
  a builder is the object that is created, dropped or altered. The nodes are statements (`is_definition`, class
  `query.DefinitionStatement`, also `is_statement`), not queries: every place that expects a query refuses them (`not_a_query`; `query.from` takes a namespace and gives `not_a_relation`). A relation
  is given as a name or as the namespace of an unaliased `query.relation(...)` (for its database schema, and to write checks as
  `users.age`).
  - Types, `query.definition.types`: `small_integer`, `integer`, `big_integer`, `text`, `boolean`, `binary`, `date`, `time`,
    `timestamp`, `timestamp_with_time_zone`, `uuid`, `json`, `decimal(precision, scale?)` and `varchar(length)`. No type of a
    dialect. **`query` checks only that a type is well formed** (`invalid_data_type`: a positive integer precision and length, a
    scale from 0 to the precision) and knows no maximum: **each translator enforces the limits of its database** (precision of a
    `decimal`, length of a `varchar`, ...) **and reports them in its descriptor**; dialect-specific types belong to the translator.
  - `query.definition.attribute_definition(name, type, { not_null?, default?, identity? })`: `default` is a literal, `query.null` or
    `query.raw(text)` without placeholder; `identity` (generated value, auto-increment) needs an integer type and no default
    (`identity_misuse`, `invalid_default`, `placeholder_in_definition`).
  - Constraints: `primary_key(names, { name? })`, `unique(names, { name? })`,
    `foreign_key(names, referenced, referenced_names, { name?, on_delete?, on_update? })` (actions `no_action` by default,
    `restrict`, `cascade`, `set_null`, `set_default`; `arity_mismatch`, `invalid_action`), `check(predicate, { name? })` (no
    aggregate, no sub-query: `aggregate_misplaced`, `subquery_in_definition`).
  - `create_relation(relation, attribute_definition..., constraint...)`: at least one attribute (`empty_list`), distinct names
    (`duplicate_name`), every attribute a constraint names or a check reads is defined (`InvalidNameError` `unknown_attribute`; `unknown_qualifier`),
    one primary key (`multiple_primary_keys`), `set_null` needs a nullable attribute. No `if_not_exists`.
    `drop_relation(relation, { if_exists? })`, `rename_relation(relation, new_name)` (`same_name`).
  - `alter_relation(relation, alteration...)` with `add_attribute(attribute_definition)`, `drop_attribute(name)`,
    `rename_attribute(name, new_name)`, `alter_attribute(name, { type?, not_null?, default?, drop_default? })` (what is not said is
    unchanged; at least one change; identity is not alterable), **`add_constraint(constraint)`** and **`drop_constraint(name)`**.
    `add_constraint` takes a constraint node and `alter_relation` applies the checks of `create_relation` that do not need the
    attributes of the relation (distinct constraint names, one primary key, a check that reads only its relation); the attributes a
    constraint names are the database's to check.
  - `create_index(name, relation, keys, { unique? })` (a key is an attribute name, ascending, or `relation.attribute:descending()`;
    no `if_not_exists`) and `drop_index(name, relation, { if_exists? })`.
  - `raw_definition(text)`: a fragment written as it is, no parameter; non-empty, valid UTF-8, no NUL, at most 65536 bytes
    (`invalid_text`).
  - **A definition binds nothing.** A literal of a default or of a check is a `constant` node (field `value`), never a `parameter`;
    the builders replace the `parameter` nodes of a check by `constant` nodes. A string constant is valid
    UTF-8, without NUL, of at most 4096 bytes (`invalid_constant`). A translator writes a constant inline and escaped: the quote
    doubled, the backslash as the dialect needs it, a number in a form that does not depend on the locale (`%.17g`); it
    needs a golden test with a hostile string for each dialect. A `raw` default or check has no placeholder and a `??` in its text is
    a literal `?`: the translator collapses `??` to `?` there too (`raw_definition` text is written as it is). Whether a migration
    runs in one transaction (transactional DDL), what a dialect cannot alter, and one statement per change are the translators'.
- Builders of an `Expression`: `equals`, `not_equals`, `less_than`, `less_than_or_equal`, `greater_than`,
  `greater_than_or_equal`, `is_null`, `is_not_null`, `between(low, high)`, `in_list(items)`, `like(pattern, escape?)`,
  `conjunction(...)`, `disjunction(...)`, `negation()`, `plus`, `minus`, `times`, `divided_by`, `modulo`,
  `ascending(nulls?)`, `descending(nulls?)` (`nulls` is `"first"`, `"last"` or `nil`) and `rename(name)`.
- `query.parameter(value)`, `query.null`, `query.conjunction(list)` and `query.disjunction(list)` (a list of predicates, given as an
  array or as arguments; the methods `a:conjunction(b)` and `a:disjunction(b)` join the receiver and the predicates that follow),
  `query.raw(text, parameters?)`: a raw fragment, every `?` of the text is a bound placeholder (`??` is a literal `?`, which a
  translator writes as `?`; the text is non-empty, valid UTF-8, without NUL and at most 65536 bytes, `invalid_text`). `like(pattern, escape?)`: the escape is one
  ASCII character that is not a control character.
- Evaluators ([ADR 0036](../../docs/adr/0036-query-evaluators.md)): `query.Evaluator` is an object-model interface of `hecate.core` for what
  turns a tree into something runnable (an SQL translator of `hecate.sql`, later an evaluator over lists); a class declares it with
  `core.class(name, nil, { implements = { query.Evaluator } })`.
  - `evaluator:name()` (a stable name, `"postgresql"`), `evaluator:capabilities()`, `evaluator:supports(kind, feature?)` (a node kind of the table
    below, or a named feature of a kind, see "Features of a kind"; `false` for an unknown one) and `evaluator:compile(root, options)`, which walks the tree once, from any query, statement or
    definition node, and returns a `query.Plan`. A node it cannot handle raises `UnsupportedNodeError` with `context.kind`, and `context.feature` when it handles the kind but refuses a feature of it (the single refusal type); it never
    ignores a node or a feature. It calls `statement:check()` on a statement before anything else (`incomplete_statement`).
  - `query.Plan` is an immutable value compared by value: `plan.parameters` (an immutable list of the values of the `parameter` nodes, each exactly once,
    **in the order in which the evaluator binds them**, which each evaluator documents: numbered placeholders (`$1`) or a list evaluator may follow the
    depth-first, left-to-right walk, sub-queries included, positional placeholders (`?`) follow the order of the text) and `plan.evaluator` (the **name** of the
    evaluator, `evaluator:name()`, a string, not the evaluator). An implementation subclasses it
    (`core.value_class("SqlPlan", query.Plan)`) and gives the further fields to the constructor, which stores them as given: the
    immutability of a plan is shallow.
  - Capabilities: every evaluator reports each key of `query.required_capabilities` with a value of `query.capability_values`:
    `collation` (`"binary"`, byte order and never the locale, or `"database"`), `like_case_sensitive` (`true`, `false` or `"database"`)
    and `integer_overflow` (`"error"`, `"wrap"` or `"database"`). An evaluator that leaves a point to the database says `"database"`.
  - Features of a kind (OQ-187): `supports(kind)` says that the evaluator handles the kind; `supports(kind, feature)` says that it also
    handles one optional feature of it, so that a dialect that refuses one variant (a `FULL JOIN` on MySQL) answers `supports("join")`
    true and `supports("join", "full")` false. `query.features[kind]` lists the names; `supports(kind, feature)` is false for an unknown
    kind or feature and for a feature of a kind that `supports(kind)` refuses. A tree that uses a refused feature is refused with
    `UnsupportedNodeError` with `context.kind` and `context.feature`; one that uses none compiles. The suite computes the features a
    tree uses (`evaluator_interface.used_features(node)`, one node, its own fields) and has a tree for each feature and a tree of the
    kind without it.

    | Kind | Features (name: what the node uses) |
    |---|---|
    | `join` | `inner`, `left`, `right`, `full`, `cross`: its `join_type` |
    | `union`, `intersection`, `difference` | `all`: `all = true` (`UNION ALL`, `INTERSECT ALL`, `EXCEPT ALL`) |
    | `insert` | `default`: a `default` in a tuple of `values`; `returning`: `returning_items` |
    | `update`, `delete` | `returning`: `returning_items` |
    | `drop_relation`, `drop_index` | `if_exists`: `if_exists = true` |
    | `alter_attribute` | `type`: a change of type; `not_null`: a change of nullability |

    A kind that is not in the table has no feature: it is supported or it is not. A new feature is added to `query.features`, to
    `used_features` and to the corpus together.
  - Helpers for implementations: see "For translators and evaluators" below.
  - The conformance suite (`require("hecate.query.evaluator_conformance")`, run from the tests of the package that implements it):
    `run(case, evaluator, options?)` takes a `hecate.test` case and checks the declaration of the interface, the capabilities, that
    `supports` agrees with `compile` over a corpus with a tree for every node kind and every feature (`corpus()`), the refusal of an unsupported kind with
    `context.kind` and of an unsupported feature with `context.kind` and `context.feature`, that every parameter of the tree is bound exactly once (the same values, none added, none dropped, compared by count: a failure never prints a value; with the optional
    `options.parameter_order = "walk"` also that they follow the walk, which the reference evaluator of the tests does), the determinism of `compile` (equal plans when compiling twice and when compiling the
    same tree built twice with no shared node, or `options.plans_equal`; an extra tree of `options.trees` gives `build` for that), that the tree is
    not changed, and the refusal of an incomplete statement. With `options.execute(plan, sources)`, an evaluator that can run a plan over
    tuples (a table by attribute name, an absent attribute is NULL) also runs the golden cases of the reference semantics, `golden`
    (comparison with NULL is unknown, a selection keeps only true, three-valued `conjunction`, `disjunction` and `negation`, `is_null`,
    the pattern language of `like`, and the cases that depend on a capability), whose truth tables are `truth_tables`. An SQL
    translator does not pass `execute`. `run` returns a report (`trees`, `compiled`, `refused`, `golden_run`, `golden_skipped`).
    Complexity: `compile` states its own in the size of the tree (ADR 0035).
- Meanings of two words. `check` is three things: `statement:check()` (a statement is complete), `query.definition.check(predicate)`
  (a check constraint of a relation) and `evaluator_interface.check_capabilities` (a capabilities table is valid). `default` is two:
  the option `default` of `attribute_definition` and `alter_attribute` (the value of an attribute, a literal, `query.null` or a raw
  fragment) and the marker `query.default` (SQL `DEFAULT`, accepted by `values` and the assignments of an update).
- Errors (`context.reason` is stable). Argument errors (`hecate.core.ArgumentError`): `query.InvalidExpressionError`,
  `query.InvalidNameError`, `query.UnsupportedNodeError` (a visitor or an evaluator without a handler for a kind, `context.kind`).
  State error (`hecate.core.StateError`): `query.QueryStateError`, for the four reasons `source_already_set`, `where_already_set`,
  `returning_already_set` and `conflicting_scope`: a builder called on a statement in a state that does not allow it. The fifth
  problem of a statement, `incomplete_statement`, is an argument error (`InvalidExpressionError`), not a state error: it is raised
  by `statement:check()`, which a translator calls on the statement it is handed, so the problem is met when `compile` receives
  the statement, as an invalid argument of `compile`.
  - `InvalidNameError`: `invalid_name`, `duplicate_name` (also for two common tables of a name), `same_name`, `ambiguous_qualifier`
    and `unknown_attribute` (a closed namespace read, `insert` or `update` on a closed relation, a definition that names an attribute it
    does not define).
  - `InvalidExpressionError`, operands: `missing_operand`, `invalid_operand`, `non_finite_number`, `null_operand`, `not_a_predicate`,
    `constant_predicate`, `empty_list`, `invalid_count`, `invalid_text`, `invalid_nulls_order`, `placeholder_mismatch`,
    `unknown_option`, `conflicting_options`, `reserved_field`. Limits: `too_deep`, `too_many_items`, `too_large`.
  - `InvalidExpressionError`, queries and statements: `not_a_query`, `not_a_relation`, `aliased_target`, `unnamed_input`,
    `unknown_qualifier`, `arity_mismatch`, `aggregate_misplaced`, `nested_aggregate`, `not_grouped`, `missing_attribute_names`,
    `invalid_recursion`, `ordering_of_ordering`, `offset_of_limit`, `attribute_in_values`, `incomplete_statement`.
  - `InvalidExpressionError`, definitions: `invalid_data_type`, `invalid_default`, `invalid_constant`, `identity_misuse`,
    `placeholder_in_definition`, `subquery_in_definition`, `invalid_action`, `multiple_primary_keys`.
- For translators and evaluators: see the next section.

### For translators and evaluators

- The node contract: `node.kind`, `node.field_names`, `node.depth`, `node.weight`, `node:children()`, `node:accept(visitor)` and
  `tostring(node)` (the canonical text of a tree, without bound values).
- `require("hecate.query.evaluator_interface")` is public API, annotated, for the implementations of `query.Evaluator`:
  - `prepare(root)`: the first step of `compile`. The root must be a node (`InvalidExpressionError` `invalid_operand`, operation
    `query.Evaluator.compile`), and a statement is checked (`statement:check()`, `incomplete_statement`). Returns `root`.
  - `walk_all(root, visit)`: calls `visit(node)` depth first, left to right, in the order of `children()`, **sub-queries included**:
    this is the walk of the tree order of the parameters (a numbered dialect binds in it; a positional one maps each node to its place in the text). `hecate.query.node.walk` is the other walk: it **stops at sub-queries**
    (a node with `is_query` other than the root), because their nodes belong to that query. Use `walk_all` to bind parameters and
    `node.walk` to inspect one level of expression. Neither deduplicates a shared node (it is visited once for each parent, at most
    `weight` times).
  - `used_features(node)`: the features (`query.features`) that one node uses, in the order of the list of its kind.
  - `check_capabilities(capabilities)`: returns `true`, or `false` and what is wrong, for the table of `capabilities()`.
  - `Evaluator`, `required_capabilities`, `capability_values`, `features`, and `query.Plan` (module `hecate.query.plan_value`) are the types.
- `require("hecate.query.evaluator_golden")` returns the data of the conformance suite (`corpus`, `incomplete`, `cases`, `truth_tables`);
  `hecate.query.evaluator_conformance` re-exports `corpus`, `golden` and `truth_tables`. A translator reads them to implement and to
  document its semantics.

### What a translator must do

`query` checks the structure of a tree and keeps hostile bytes out of it; the text of a statement is written by a translator
(`hecate.sql`), and these are its duties.

- **Identifiers**: quote every name, with the quote character doubled (`"` for PostgreSQL and SQLite, `` ` `` for MySQL, `]` as
  `]]` for SQL Server). A valid name is a non-empty string of valid UTF-8, at most 128 bytes, without control character.
- **The `like` escape** is any printable ASCII character, the quote and the backslash included, so a translator writes it inline
  and escaped like any other string constant (never concatenated as it is).
- **Inline constants** (a default, a check, the escape): written with the escaping of the dialect (the quote doubled, the backslash as
  the dialect needs it) and a **locale-independent** number format (`%.17g` or exact integer text; never `tostring` under a locale
  that changes the decimal point). `-0.0` and `math.mininteger` are valid values and must be written correctly (`-9223372036854775808`
  is not a literal of every dialect: use a form that is).
- **Type limits** (precision of a `decimal`, length of a `varchar`, ...) are the translator's: `query` checks the form only.
- **Raw text** (`query.raw`, `raw_definition`) is the author's responsibility; `query` bounds it (valid UTF-8, no NUL, at most
  65536 bytes) and binds the values of a `raw` fragment. **The total size of the inline text of a definition is not bounded
  by `query`**: a translator that needs a bound applies its own.
- Call `statement:check()` first (`prepare` does it), then bind every `parameter` exactly once and document the order of `plan.parameters`.
  A dialect with numbered placeholders may bind in the order of `walk_all`. **A positional (`?`) dialect builds `plan.parameters` in
  the order of the text**: the walk gives the tree order, and the translator maps each `parameter` node to its position in the text
  (a `SELECT` item comes before the `WHERE` in the text, while the tree visits its input first).

### Performance

Building a node is linear in the size of its arguments. `lua tools/run.lua bench query/build` measures the trees built per
second (a selection, an `in_list` of a thousand items, an insert of a thousand tuples) and the walk a translator makes.

### NULL

Lua `nil` is never an operand (it is an error: `missing_operand`). The NULL of the database is `query.null`, an
expression that can be projected; it is never compared with an operator (`x = NULL` is never true), test it with `is_null()` and `is_not_null()`.
This holds on both sides of an operator: `query.null:equals(1)` is refused like `users.id:equals(query.null)` (`null_operand`). An
order key (`ascending()`, `descending()`) takes part in an `ordering` or an index only: no operator, `is_null` or `rename` applies to it
(`invalid_operand`).

### Node kinds

The fields of a kind, in walk order (`children` returns the nodes among them in this order; a translator numbers parameters in a
depth-first, left-to-right walk). A `NodeList` is read by index, measured with `#`, and immutable.

| Node kind | Fields |
|---|---|
| `relation` | `name`, `database_schema?`, `alias?`, `attribute_names` (`NodeList` of strings; empty for an open namespace) |
| `selection` | `input`, `predicate` |
| `projection` | `input`, `items` (`NodeList`, non-empty) |
| `ordering` | `input` (never an `ordering`), `keys` (`NodeList` of `order_key`, non-empty) |
| `limit`, `offset` | `input` (of an `offset`: never a `limit`), `count` (non-negative integer) |
| `distinct` | `input` |
| `attribute` | `qualifier` (alias, else relation name), `name` |
| `parameter` | `value` (boolean, finite number, string or typed value; bound) |
| `constant` | `value` (boolean, finite number or string; written inline, escaped; definitions only) |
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
| `renamed_query` | `input`, `alias` (the node behind a derived table) |
| `scalar_query`, `exists` | `query` |
| `in_query` | `operand`, `query` |
| `common_table` | `name`, `definition`, `recursive`, `attribute_names` (`NodeList` of strings) |
| `with` | `definitions` (`NodeList` of `common_table`, non-empty), `body` |
| `insert` | `relation`, `attribute_names` (`NodeList` of strings, non-empty), `tuples?` (`NodeList` of `tuple`) xor `query?`, `returning_items?` (`NodeList`) |
| `tuple` | `items` (`NodeList` of value expressions, `null` or `default`) |
| `default` | none (not an expression) |
| `update` | `relation`, `assignments` (`NodeList` of `assignment`, sorted by name), `predicate?`, `covers_all` (boolean), `returning_items?` |
| `assignment` | `name`, `value` |
| `delete` | `relation`, `predicate?`, `covers_all` (boolean), `returning_items?` |
| `attribute_definition` | `name`, `type` (a data type node), `not_null`, `default?` (`constant`, `null` or `raw`), `identity` |
| `integer_type` | `size` (`small`, `normal`, `big`) |
| `decimal_type` | `precision`, `scale` |
| `varchar_type` | `length` |
| `timestamp_type` | `with_time_zone` |
| `text_type`, `boolean_type`, `binary_type`, `date_type`, `time_type`, `uuid_type`, `json_type` | none |
| `array_type` | `element` (a data type node; PostgreSQL only) |
| `primary_key`, `unique` | `constraint_name?`, `attribute_names` (`NodeList` of strings, non-empty) |
| `foreign_key` | `constraint_name?`, `attribute_names`, `referenced_name`, `referenced_database_schema?`, `referenced_attribute_names`, `on_delete`, `on_update` |
| `check` | `constraint_name?`, `predicate` |
| `create_relation` | `name`, `database_schema?`, `attributes` (`NodeList` of `attribute_definition`, non-empty), `constraints` (`NodeList`, in the order given) |
| `drop_relation` | `name`, `database_schema?`, `if_exists` |
| `rename_relation` | `name`, `database_schema?`, `new_name` |
| `alter_relation` | `name`, `database_schema?`, `alterations` (`NodeList`, non-empty, in order) |
| `add_attribute` | `attribute` (an `attribute_definition`) |
| `drop_attribute` | `name` |
| `rename_attribute` | `name`, `new_name` |
| `alter_attribute` | `name`, `type?`, `not_null?`, `default?`, `drop_default` |
| `add_constraint` | `constraint` (a `primary_key`, `unique`, `foreign_key` or `check`) |
| `drop_constraint` | `name` |
| `index_key` | `name`, `direction` (`ascending`, `descending`) |
| `create_index` | `name`, `relation_name`, `database_schema?`, `keys` (`NodeList` of `index_key`, non-empty), `unique` |
| `drop_index` | `name`, `relation_name`, `database_schema?`, `if_exists` |
| `raw_definition` | `text` |

## Layout

```text
src/hecate/query/init.lua   public entry point
src/hecate/query/{errors,node,namespace,expression,aggregate,query_expression,statement,data_type,definition}.lua
src/hecate/query/{evaluator_interface,plan_value,evaluator_golden,evaluator_conformance}.lua
tests/unit/  tests/support/
examples/    benchmarks/build.lua
```
