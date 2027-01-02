-- The data of the conformance suite of evaluators (ADR 0036): the corpus of trees (one or more per node kind) and the golden
-- cases of the reference semantics. Built once, from the public builders; used by `hecate.query.evaluator_conformance`.
-- Public API: a translator reads `cases` and `truth_tables` (re-exported by the conformance suite as `golden` and
-- `truth_tables`) to implement and to document the semantics; the module returns plain data and builds no dialect.
global <const> require, ipairs

local query = require("hecate.query")

local definition = query.definition
local types = definition.types

-- The trees ---------------------------------------------------------------------------------------------------------

--- The relations of the corpus, made anew by each call so that two corpora share no node.
local function relations()
  return query.relation("users", { attribute_names = { "id", "email", "active", "score" } }),
    query.relation("orders", { attribute_names = { "id", "user_id", "total" } }),
    query.relation("people", { attribute_names = { "id", "email" } })
end

--- The corpus of trees, built anew by each call: two calls give trees that share no node (an evaluator whose plan depends on
--- the identity of the nodes, not on the tree, is caught by comparing the plans of the two).
--- Complexity: time O(1), space O(1)
---@return { name: string, root: hecate.query.Node }[] trees
local function corpus()
  local users, orders, people = relations()
  local trees = {}
  local function add(name, root) trees[#trees + 1] = { name = name, root = root } end

  -- The smallest trees first: an evaluator of few kinds compiles these.
  add("relation", query.from(users))
  add("projection of attributes", query.from(users):projection(users.id, users.email))
  add("selection of a conjunction", query.from(users):selection(users.email:equals("m@x"):conjunction(users.id:equals(7),
    users.active:not_equals(true))):projection(users.email))
  -- Distinct, unordered values: an evaluator that sorts or reverses the parameters is caught.
  add("selection and projection", query.from(users):selection(users.email:equals("m@x")):projection(users.id, users.email:rename("mail")))
  add("ordering, offset, limit and distinct", query.from(users):selection(users.score:greater_than(30)):distinct()
    :ordering(users.id:descending("last")):offset(5):limit(10))
  add("predicates", query.from(users):selection(query.conjunction(
    users.score:between(10, 90), users.email:in_list({ "z", "a", "m" }), users.email:like("a%", "\\"),
    users.active:is_null():negation(), users.id:is_not_null(),
    query.disjunction(users.score:less_than_or_equal(5), users.score:not_equals(7), users.score:less_than(1),
      users.score:greater_than_or_equal(2)))))
  add("arithmetic and null", query.from(users):projection(users.score:plus(3):minus(2):times(5):divided_by(4):modulo(9), query.null))
  add("raw fragment", query.from(users):selection(query.raw("score > ? AND email <> ?", { 9, "w" })))
  add("join", query.from(users):join(query.from(orders), users.id:equals(orders.user_id)):selection(orders.total:greater_than(99)))
  add("left join", query.from(users):left_join(query.from(orders), users.id:equals(orders.user_id)))
  add("right join", query.from(users):right_join(query.from(people), users.id:equals(people.id)))
  add("full join", query.from(users):full_join(query.from(orders), users.id:equals(orders.user_id)))
  add("cross join", query.from(users):cross_join(query.from(orders)))
  local first = query.from(users):selection(users.id:equals(3)):projection(users.id)
  local second = query.from(orders):selection(orders.total:equals(2)):projection(orders.id)
  add("union", first:union(second))
  add("union all", first:union_all(second))
  add("intersection", first:intersection(second))
  add("intersection all", first:intersection_all(second))
  add("difference", first:difference(second))
  add("difference all", first:difference_all(second))
  add("grouping and having", query.from(orders):selection(orders.total:greater_than(4)):grouping(orders.user_id)
    :having(query.count():greater_than(2)):projection(orders.user_id, query.count(), query.sum(orders.total),
      query.average(orders.total), query.minimum(orders.total), query.maximum(orders.total), query.count_distinct(orders.id)))
  add("derived table", query.from(query.relation(first, { alias = "ids" })))
  add("scalar sub-query", query.from(users):selection(users.score:equals(
    query.from(orders):selection(orders.total:equals(8)):projection(query.maximum(orders.total)):scalar())))
  add("exists sub-query", query.from(users):selection(query.from(orders):selection(orders.user_id:equals(6)):exists():negation()))
  add("in sub-query", query.from(users):selection(users.id:in_query(query.from(orders):selection(orders.total:equals(5)):projection(orders.user_id))))
  local recent = query.common_table("recent", query.from(orders):selection(orders.total:greater_than(7)):projection(orders.user_id),
    { attribute_names = { "user_id" } })
  add("common table expression", query.with({ recent }, query.from(recent:relation()):projection(recent:relation().user_id)))
  add("insert values", query.insert(users, { "email", "active", "score" }):values({ "b@x", true, 3 }, { "a@x", query.null, 4 }))
  add("insert with default in values", query.insert(users, { "email", "active", "score" }):values({ "b@x", true, 3 },
    { "a@x", query.null, query.default }))
  add("insert with returning", query.insert(users, { "email", "score" }):values({ "c@x", 5 }):returning(users.id))
  add("insert from query", query.insert(people, { "id", "email" }):from(query.from(users):selection(users.score:equals(1))
    :projection(users.id, users.email)))
  add("update", query.update(users, { email = "n@x", score = users.score:plus(1) }):where(users.id:equals(4)))
  add("update with returning", query.update(users, { score = 0 }):where(users.id:equals(9)):returning(users.id, users.score))
  add("update all rows", query.update(users, { active = false }):unrestricted())
  add("delete", query.delete(users):where(users.email:like("%@old")))
  add("delete with returning", query.delete(users):where(users.id:equals(11)):returning(users.id))
  add("delete all rows", query.delete(orders):unrestricted())

  add("create relation", definition.create_relation("accounts",
    definition.attribute_definition("id", types.big_integer, { not_null = true, identity = true }),
    definition.attribute_definition("owner", types.integer),
    definition.attribute_definition("ratio", types.decimal(10, 2), { default = 0 }),
    definition.attribute_definition("name", types.varchar(40), { default = "none" }),
    definition.attribute_definition("note", types.text, { default = query.null }),
    definition.attribute_definition("flag", types.boolean),
    definition.attribute_definition("blob", types.binary),
    definition.attribute_definition("born", types.date),
    definition.attribute_definition("at", types.time),
    definition.attribute_definition("seen", types.timestamp),
    definition.attribute_definition("seen_zone", types.timestamp_with_time_zone),
    definition.attribute_definition("ref", types.uuid),
    definition.attribute_definition("doc", types.json),
    definition.attribute_definition("tiny", types.small_integer),
    definition.attribute_definition("raw_default", types.text, { default = query.raw("'x'") }),
    definition.primary_key({ "id" }), definition.unique({ "name" }, { name = "uq_name" }),
    definition.foreign_key({ "owner" }, "users", { "id" }, { on_delete = "cascade" }),
    definition.check(query.relation("accounts").ratio:greater_than_or_equal(0), { name = "ck_ratio" })))
  add("create relation with an array", definition.create_relation("tagged",
    definition.attribute_definition("tags", types.array(types.text))))
  add("drop relation", definition.drop_relation("accounts"))
  add("drop relation if exists", definition.drop_relation("accounts", { if_exists = true }))
  add("rename relation", definition.rename_relation("accounts", "clients"))
  add("alter relation", definition.alter_relation("accounts",
    definition.add_attribute(definition.attribute_definition("extra", types.integer)),
    definition.drop_attribute("blob"), definition.rename_attribute("note", "memo"),
    definition.alter_attribute("ratio", { type = types.big_integer, not_null = true, default = 1 }),
    definition.alter_attribute("flag", { drop_default = true }),
    definition.add_constraint(definition.unique({ "memo" })), definition.drop_constraint("uq_name")))
  add("alter attribute type", definition.alter_relation("accounts",
    definition.alter_attribute("ratio", { type = types.big_integer })))
  add("alter attribute nullability", definition.alter_relation("accounts",
    definition.alter_attribute("ratio", { not_null = false })))
  add("create index", definition.create_index("ix_owner", "accounts", { "owner", query.relation("accounts").name:descending() },
    { unique = true }))
  add("drop index", definition.drop_index("ix_owner", "accounts"))
  add("drop index if exists", definition.drop_index("ix_owner", "accounts", { if_exists = true }))
  add("raw definition", definition.raw_definition("COMMENT ON TABLE accounts IS 'x'"))
  return trees
end

--- Statements that are not complete: an `insert` without source, an `update` and a `delete` that say neither `where` nor
--- `unrestricted`. `check` raises `incomplete_statement` for each.
--- Complexity: time O(1), space O(1)
---@return { name: string, root: hecate.query.Node, missing: string, kind: string }[] statements
local function incomplete()
  local users = relations()
  return {
    { name = "insert without a source", root = query.insert(users, { "email" }), missing = "source", kind = "insert" },
    { name = "update without where", root = query.update(users, { active = false }), missing = "where", kind = "update" },
    { name = "delete without where", root = query.delete(users), missing = "where", kind = "delete" },
  }
end

-- The reference semantics (ADR 0036, data-access.md) -----------------------------------------------------------------

local t = query.relation("t")
local base = query.from(t)

-- The three truth values, written as strings so that the tables below are plain data. The result of a conjunction,
-- disjunction or negation is one of them, and a selection keeps a tuple only when it is "true" (the three-valued logic of ISO/IEC 9075-2; ADR 0036).
local TRUE, FALSE, UNKNOWN = "true", "false", "unknown"

local truth_tables = {
  conjunction = {
    [TRUE] = { [TRUE] = TRUE, [FALSE] = FALSE, [UNKNOWN] = UNKNOWN },
    [FALSE] = { [TRUE] = FALSE, [FALSE] = FALSE, [UNKNOWN] = FALSE },
    [UNKNOWN] = { [TRUE] = UNKNOWN, [FALSE] = FALSE, [UNKNOWN] = UNKNOWN },
  },
  disjunction = {
    [TRUE] = { [TRUE] = TRUE, [FALSE] = TRUE, [UNKNOWN] = TRUE },
    [FALSE] = { [TRUE] = TRUE, [FALSE] = FALSE, [UNKNOWN] = UNKNOWN },
    [UNKNOWN] = { [TRUE] = TRUE, [FALSE] = UNKNOWN, [UNKNOWN] = UNKNOWN },
  },
  negation = { [TRUE] = FALSE, [FALSE] = TRUE, [UNKNOWN] = UNKNOWN },
}

-- Nine tuples, one per pair of truth values of `p = 1` and `q = 1`: the attribute is 1 (true), 2 (false) or absent (NULL,
-- so the comparison is unknown).
local value_of = { [TRUE] = 1, [FALSE] = 2 }
local outcomes = { TRUE, FALSE, UNKNOWN }
local pairs_rows, pair_values = {}, {}
for _, p in ipairs(outcomes) do
  for _, q in ipairs(outcomes) do
    local id = #pairs_rows + 1
    pairs_rows[id] = { id = id, p = value_of[p], q = value_of[q] }
    pair_values[id] = { p = p, q = q }
  end
end

--- The identifiers of the tuples for which `outcome(p, q)` is true.
local function kept(outcome)
  local ids = {}
  for id, pair in ipairs(pair_values) do
    if outcome(pair.p, pair.q) == TRUE then ids[#ids + 1] = id end
  end
  return ids
end

local p_true, q_true = t.p:equals(1), t.q:equals(1)

local function negated(value) return truth_tables.negation[value] end

local cases = {}
local function case(fields) cases[#cases + 1] = fields end

case({ name = "a comparison with NULL is unknown, and a selection keeps only true",
  rule = "comparison with NULL is unknown",
  root = base:selection(t.a:equals(1)), sources = { t = { { id = 1, a = 1 }, { id = 2, a = 2 }, { id = 3 } } }, expected = { 1 } })
case({ name = "not_equals with NULL is unknown too",
  rule = "comparison with NULL is unknown",
  root = base:selection(t.a:not_equals(1)), sources = { t = { { id = 1, a = 1 }, { id = 2, a = 2 }, { id = 3 } } }, expected = { 2 } })
case({ name = "NULL is not equal to NULL",
  rule = "comparison with NULL is unknown",
  root = base:selection(t.a:equals(t.b)),
  sources = { t = { { id = 1, a = 1, b = 1 }, { id = 2, a = 1, b = 2 }, { id = 3, b = 1 }, { id = 4 }, { id = 5, a = 1 } } },
  expected = { 1 } })
case({ name = "not_equals of two attributes drops the tuples with a NULL",
  rule = "comparison with NULL is unknown",
  root = base:selection(t.a:not_equals(t.b)),
  sources = { t = { { id = 1, a = 1, b = 1 }, { id = 2, a = 1, b = 2 }, { id = 3, b = 1 }, { id = 4 }, { id = 5, a = 1 } } },
  expected = { 2 } })
case({ name = "negation of unknown is unknown",
  rule = "negation of unknown is unknown",
  root = base:selection(t.a:equals(1):negation()), sources = { t = { { id = 1, a = 1 }, { id = 2, a = 2 }, { id = 3 } } },
  expected = { 2 } })
case({ name = "conjunction follows the three-valued logic",
  rule = "conjunction",
  root = base:selection(p_true:conjunction(q_true)), sources = { t = pairs_rows },
  expected = kept(function(p, q) return truth_tables.conjunction[p][q] end) })
case({ name = "disjunction follows the three-valued logic",
  rule = "disjunction",
  root = base:selection(p_true:disjunction(q_true)), sources = { t = pairs_rows },
  expected = kept(function(p, q) return truth_tables.disjunction[p][q] end) })
case({ name = "negation of a conjunction",
  rule = "negation of unknown is unknown",
  root = base:selection(p_true:conjunction(q_true):negation()), sources = { t = pairs_rows },
  expected = kept(function(p, q) return negated(truth_tables.conjunction[p][q]) end) })
case({ name = "negation of a disjunction",
  rule = "negation of unknown is unknown",
  root = base:selection(p_true:disjunction(q_true):negation()), sources = { t = pairs_rows },
  expected = kept(function(p, q) return negated(truth_tables.disjunction[p][q]) end) })
case({ name = "negation of the second operand",
  rule = "negation of unknown is unknown",
  root = base:selection(p_true:conjunction(q_true:negation())), sources = { t = pairs_rows },
  expected = kept(function(p, q) return truth_tables.conjunction[p][negated(q)] end) })
case({ name = "is_null is the test of NULL; false and 0 are not NULL",
  rule = "is_null",
  root = base:selection(t.a:is_null()), sources = { t = { { id = 1, a = 0 }, { id = 2, a = false }, { id = 3 }, { id = 4, a = 1 } } },
  expected = { 3 } })
case({ name = "is_not_null keeps what is not NULL",
  rule = "is_null",
  root = base:selection(t.a:is_not_null()), sources = { t = { { id = 1, a = 0 }, { id = 2, a = false }, { id = 3 }, { id = 4, a = 1 } } },
  expected = { 1, 2, 4 } })
case({ name = "0 and false are values, not NULL, and they differ",
  rule = "absent attribute is NULL; false and 0 are not",
  root = base:selection(t.a:equals(0)), sources = { t = { { id = 1, a = 0 }, { id = 2, a = false }, { id = 3 } } },
  expected = { 1 } })

local words = { { id = 1, s = "abc" }, { id = 2, s = "abd" }, { id = 3, s = "ab" }, { id = 4, s = "a%c" }, { id = 5, s = "xabc" },
  { id = 6, s = "a_c" }, { id = 7 } }
case({ name = "like: % matches any sequence, also an empty one", rule = "like",
  root = base:selection(t.s:like("ab%")), sources = { t = words }, expected = { 1, 2, 3 } })
case({ name = "like: % at the start", rule = "like",
  root = base:selection(t.s:like("%abc")), sources = { t = words }, expected = { 1, 5 } })
case({ name = "like: _ matches exactly one character", rule = "like",
  root = base:selection(t.s:like("ab_")), sources = { t = words }, expected = { 1, 2 } })
case({ name = "like: _ matches the characters % and _ too", rule = "like",
  root = base:selection(t.s:like("a_c")), sources = { t = words }, expected = { 1, 4, 6 } })
case({ name = "like: the escape character makes % literal", rule = "like",
  root = base:selection(t.s:like("a\\%c", "\\")), sources = { t = words }, expected = { 4 } })
case({ name = "like: the escape character makes _ literal", rule = "like",
  root = base:selection(t.s:like("a\\_c", "\\")), sources = { t = words }, expected = { 6 } })
case({ name = "like: % alone matches every string and no NULL", rule = "like",
  root = base:selection(t.s:like("%")), sources = { t = words }, expected = { 1, 2, 3, 4, 5, 6 } })
case({ name = "like of NULL is unknown, also under a negation", rule = "like",
  root = base:selection(t.s:like("ab%"):negation()), sources = { t = words }, expected = { 4, 5, 6 } })

-- Choices the reference semantics leave to the evaluator: a case runs only when `capabilities()` makes the stated choice.
case({ name = "binary collation orders by byte", rule = "collation", requires = { collation = "binary" },
  root = base:selection(t.s:less_than("a")), sources = { t = { { id = 1, s = "b" }, { id = 2, s = "B" }, { id = 3, s = "a" } } },
  expected = { 2 } })
case({ name = "binary collation sorts uppercase before lowercase", rule = "collation", requires = { collation = "binary" },
  root = base:ordering(t.s:ascending()), sources = { t = { { id = 1, s = "b" }, { id = 2, s = "B" }, { id = 3, s = "a" } } },
  expected = { 2, 3, 1 } })
case({ name = "a case-sensitive like tells a from A", rule = "like_case_sensitive", requires = { like_case_sensitive = true },
  root = base:selection(t.s:like("ab%")), sources = { t = { { id = 1, s = "abc" }, { id = 2, s = "ABC" } } }, expected = { 1 } })
case({ name = "a case-insensitive like does not", rule = "like_case_sensitive", requires = { like_case_sensitive = false },
  root = base:selection(t.s:like("ab%")), sources = { t = { { id = 1, s = "abc" }, { id = 2, s = "ABC" } } }, expected = { 1, 2 } })

return { corpus = corpus, incomplete = incomplete, cases = cases, truth_tables = truth_tables }
