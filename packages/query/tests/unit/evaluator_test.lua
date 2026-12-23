---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- ADR 0036: the `Evaluator` interface, `Plan`, the capability keys and the conformance suite, tested with a small evaluator
-- of the tests (tests/support/reference_evaluator.lua) and with evaluators that each break one rule.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local node = require("hecate.query.node")
local interface = require("hecate.query.evaluator_interface")
local conformance = require("hecate.query.evaluator_conformance")
local T = test.Case("EvaluatorTest")

local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local reference = dofile(here .. "/../support/reference_evaluator.lua")

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })

-- The interface -------------------------------------------------------------------------------------------------------

function T:test_evaluator_is_an_interface_of_the_object_model()
  self:assert_true(core.is_interface(query.Evaluator))
  self:assert_true(core.implements(reference.new(), query.Evaluator))
end

function T:test_a_class_without_every_method_cannot_be_finalised()
  local Partial = core.class("PartialEvaluator", nil, { implements = { query.Evaluator } })
  function Partial:name() return "partial" end
  local err = self:assert_error(function() core.finalise(Partial) end)
  self:assert_true(core.is_instance_of(err, core.ConformanceError), tostring(err))
  self:assert_equal("hecate.core.ConformanceError", err.code)
  self:assert_true(err.message:find("compile", 1, true) ~= nil, err.message)
end

-- Capabilities --------------------------------------------------------------------------------------------------------

function T:test_the_required_capability_keys_are_documented_with_their_values()
  self:assert_equal(3, #query.required_capabilities)
  self:assert_equal("collation", query.required_capabilities[1])
  self:assert_equal("like_case_sensitive", query.required_capabilities[2])
  self:assert_equal("integer_overflow", query.required_capabilities[3])
  self:assert_equal(2, #query.capability_values.collation)
  self:assert_equal(3, #query.capability_values.like_case_sensitive)
  self:assert_equal(false, query.capability_values.like_case_sensitive[2])
  self:assert_equal("wrap", query.capability_values.integer_overflow[2])
  self:assert_error(function() query.capability_values.collation = {} end)
  self:assert_error(function() query.required_capabilities[1] = "x" end)
end

function T:test_check_capabilities_names_the_key_that_is_wrong()
  local ok = interface.check_capabilities({ collation = "database", like_case_sensitive = "database", integer_overflow = "wrap" })
  self:assert_true(ok)
  local missing, problem = interface.check_capabilities({ collation = "binary", like_case_sensitive = false })
  self:assert_false(missing)
  self:assert_true(problem:find("integer_overflow", 1, true) ~= nil, problem)
  local invalid, message = interface.check_capabilities({ collation = "locale", like_case_sensitive = false, integer_overflow = "error" })
  self:assert_false(invalid)
  self:assert_true(message:find("collation", 1, true) ~= nil, message)
  self:assert_false((interface.check_capabilities("table")))
end

-- Plan ----------------------------------------------------------------------------------------------------------------

function T:test_a_plan_is_an_immutable_value_with_parameters_and_an_evaluator_name()
  local values = { "b", 2 }
  local plan = query.Plan({ parameters = values, evaluator = "lists" })
  values[1] = "changed"
  self:assert_equal("b", plan.parameters[1])
  self:assert_equal(2, #plan.parameters)
  self:assert_equal("lists", plan.evaluator)
  self:assert_error(function() plan.evaluator = "other" end)
  self:assert_error(function() plan.parameters[1] = "x" end)
  self:assert_true(plan == query.Plan({ parameters = { "b", 2 }, evaluator = "lists" }))
  self:assert_false(plan == query.Plan({ parameters = { 2, "b" }, evaluator = "lists" }))
  self:assert_false(plan == query.Plan({ parameters = { "b", 2 }, evaluator = "sql" }))
end

function T:test_a_plan_is_subclassed_to_hold_what_runs_it()
  local TextPlan = core.value_class("TextPlan", query.Plan)
  core.finalise(TextPlan)
  local plan = TextPlan({ parameters = { 1 }, evaluator = "postgresql", text = "SELECT 1 WHERE $1" })
  self:assert_equal("SELECT 1 WHERE $1", plan.text)
  self:assert_true(core.is_instance_of(plan, query.Plan))
end

function T:test_a_plan_refuses_what_is_not_a_name_or_a_sequence()
  local function reason(fields) return self:assert_error(function() query.Plan(fields) end).context.reason end
  self:assert_equal("invalid_operand", reason({ parameters = {}, evaluator = "" }))
  self:assert_equal("invalid_operand", reason({ parameters = {} }))
  self:assert_equal("invalid_operand", reason({ evaluator = "x" }))
  self:assert_equal("missing_operand", reason({ parameters = { 1, nil, 3 }, evaluator = "x" }))
end

-- prepare and walk_all --------------------------------------------------------------------------------------------------

function T:test_prepare_refuses_a_root_that_is_not_a_node_and_an_incomplete_statement()
  self:assert_error(function() interface.prepare({}) end)
  local err = self:assert_error(function() interface.prepare(query.delete(users)) end)
  self:assert_equal("incomplete_statement", err.context.reason)
  local complete = query.delete(users):unrestricted()
  self:assert_same(complete, interface.prepare(complete))
  local selection = query.from(users):selection(users.id:equals(1))
  self:assert_same(selection, interface.prepare(selection))
end

function T:test_walk_all_follows_children_order_and_enters_sub_queries()
  local sub = query.from(users):selection(users.id:equals("inner")):projection(users.id)
  local tree = query.from(users):selection(users.id:equals("first"):conjunction(users.id:in_query(sub), users.id:equals("last")))
  local values = {}
  interface.walk_all(tree, function(current) if current.kind == "parameter" then values[#values + 1] = current.value end end)
  self:assert_equal({ "first", "inner", "last" }, values)
  local shallow = {}
  node.walk(tree, function(current) if current.kind == "parameter" then shallow[#shallow + 1] = current.value end end)
  self:assert_equal({ "first", "last" }, shallow)
end

-- The conformance suite accepts a conforming evaluator ----------------------------------------------------------------

function T:test_a_conforming_small_evaluator_passes_and_refuses_the_other_kinds()
  -- the reference evaluator binds in the order of the walk and opts into the check of that order
  local report = conformance.run(self, reference.new(), { execute = reference.execute, parameter_order = "walk" })
  self:assert_true(report.trees > 30)
  self:assert_true(report.compiled > 0)
  self:assert_true(report.refused > report.compiled)
  self:assert_equal(report.trees, report.compiled + report.refused)
end

function T:test_the_golden_cases_run_on_what_the_small_evaluator_supports_and_skip_the_rest()
  local report = conformance.run(self, reference.new(), { execute = reference.execute })
  self:assert_true(report.golden_run >= 12, tostring(report.golden_run))
  local skipped = table.concat(report.golden_skipped, "\n")
  self:assert_true(skipped:find("like", 1, true) ~= nil, skipped)
  self:assert_true(skipped:find("kind like is not supported", 1, true) ~= nil, skipped)
end

function T:test_an_evaluator_of_every_kind_passes_without_execute()
  local report = conformance.run(self, reference.new({ everything = true }))
  self:assert_equal(0, report.refused)
  self:assert_equal(report.trees, report.compiled)
  self:assert_equal(0, report.golden_run)
end

function T:test_extra_trees_are_checked_after_the_corpus()
  local before = conformance.run(self, reference.new())
  local report = conformance.run(self, reference.new(), { trees = { { name = "mine", root = query.from(users) } } })
  self:assert_equal(before.trees + 1, report.trees)
end

-- ...and fails the ones that break a rule -----------------------------------------------------------------------------

local function fails(case, options, pattern, run_options)
  local evaluator = reference.new(options)
  return case:assert_error(function() conformance.run(case, evaluator, run_options) end, pattern)
end

function T:test_an_evaluator_that_ignores_an_unsupported_node_fails()
  fails(self, { ignore_unknown = true }, "unsupported kind: supports%(.-%) is false but compile accepted the tree")
end

function T:test_an_evaluator_that_declares_its_own_order_of_binding_passes_the_default_check()
  -- it binds in reverse (a positional dialect binds in the order of the text): every value is bound once, which is the rule
  local report = conformance.run(self, reference.new({ reorder = true }))
  self:assert_equal(report.trees, report.compiled + report.refused)
  conformance.run(self, reference.new({ reorder = true, everything = true }))
end

function T:test_an_evaluator_that_opts_into_the_order_of_the_walk_fails_when_it_reorders()
  fails(self, { reorder = true }, "parameter order: parameter %d+ must be the value of the %d+%-th parameter node",
    { parameter_order = "walk" })
  conformance.run(self, reference.new(), { parameter_order = "walk", execute = reference.execute })
end

function T:test_the_parameter_order_option_takes_nothing_but_walk()
  self:assert_error(function() conformance.run(self, reference.new(), { parameter_order = "text" }) end, "%[options%] parameter_order")
end

function T:test_an_evaluator_that_mutates_the_tree_fails()
  fails(self, { mutate = true }, "mutation: compile changed the tree")
end

function T:test_an_evaluator_that_omits_a_capability_key_fails()
  for _, key in ipairs({ "collation", "like_case_sensitive", "integer_overflow" }) do
    fails(self, { omit_capability = key }, key)
  end
  fails(self, { omit_capability = "collation" }, "%[capabilities%]")
end

function T:test_an_evaluator_with_a_capability_value_out_of_range_fails()
  fails(self, { invalid_capability = true }, "%[capabilities%].*invalid value")
end

function T:test_an_evaluator_that_does_not_check_a_statement_fails()
  fails(self, { everything = true, skip_check = true }, "%[incomplete statement: insert without a source%] compile must refuse it")
end

function T:test_a_nondeterministic_evaluator_fails_unless_it_compares_its_plans()
  fails(self, { nondeterministic = true }, "determinism: compiling the same tree twice must give equal plans")
  local equal = function(a, b) return a.parameters == b.parameters and a.evaluator == b.evaluator end
  conformance.run(self, reference.new({ nondeterministic = true }), { plans_equal = equal })
end

function T:test_a_class_that_does_not_declare_the_interface_fails()
  local Loose = core.class("LooseEvaluator")
  function Loose:name() return "loose" end
  function Loose:capabilities() return { collation = "binary", like_case_sensitive = true, integer_overflow = "error" } end
  function Loose:supports() return false end
  function Loose:compile() error("never") end
  core.finalise(Loose)
  self:assert_error(function() conformance.run(self, Loose()) end, "%[interface%]")
end

function T:test_an_evaluator_that_supports_a_kind_but_refuses_it_fails()
  local Refuser = core.class("RefusingEvaluator", reference.Evaluator)
  function Refuser:compile(root)
    error(query.UnsupportedNodeError("refused", { context = { kind = root.kind } }))
  end
  core.finalise(Refuser)
  self:assert_error(function() conformance.run(self, Refuser({ everything = true })) end,
    "supports%(%) agrees with compile: every kind and feature is supported but compile raised")
end

function T:test_an_evaluator_that_raises_the_wrong_kind_fails()
  local Wrong = core.class("WrongKindEvaluator", reference.Evaluator)
  function Wrong:compile()
    error(query.UnsupportedNodeError("refused", { context = { kind = "no_such_kind" } }))
  end
  core.finalise(Wrong)
  self:assert_error(function() conformance.run(self, Wrong({ supported = {} })) end, "context%.kind must be a kind of the tree")
end

function T:test_a_wrong_result_of_a_golden_case_fails()
  local function execute_nothing() return {} end
  self:assert_error(function() conformance.run(self, reference.new(), { execute = execute_nothing }) end, "%[golden")
end

function T:test_a_golden_case_that_needs_a_capability_is_skipped_when_the_evaluator_chose_otherwise()
  local binary = conformance.run(self, reference.new(), { execute = reference.execute })
  local database = conformance.run(self, reference.new({ collation = "database" }), { execute = reference.execute })
  self:assert_equal(binary.golden_run - 1, database.golden_run)
  self:assert_true(table.concat(database.golden_skipped, "\n"):find("needs collation = binary", 1, true) ~= nil)
end

-- Each check of the suite is shown to fail an evaluator that breaks exactly its rule (the label of the assertion is pinned) ---

function T:test_an_evaluator_that_binds_a_value_twice_fails()
  fails(self, { duplicate_parameter = true }, "parameter binding: one bound value per parameter node, each exactly once")
  fails(self, { duplicate_parameter = true, reorder = true }, "parameter binding: one bound value per parameter node")
end

function T:test_an_evaluator_that_drops_a_bound_value_fails()
  fails(self, { drop_parameter = true }, "parameter binding: one bound value per parameter node, each exactly once")
end

function T:test_an_evaluator_that_binds_another_value_of_the_right_count_fails()
  fails(self, { replace_parameter = true }, "parameter binding: the bound values must be those of the parameter nodes, none added and none dropped %(1 added, 1 dropped%)")
end

function T:test_an_evaluator_that_raises_a_plain_error_for_an_unsupported_kind_fails()
  fails(self, { plain_error = true }, "unsupported kind: compile must raise UnsupportedNodeError")
end

function T:test_an_evaluator_that_returns_a_table_instead_of_a_plan_fails()
  fails(self, { plain_plan = true }, "compile must return a hecate%.query%.Plan")
end

function T:test_an_evaluator_whose_plan_names_another_evaluator_fails()
  fails(self, { wrong_evaluator_name = true }, "plan%.evaluator must be the name of the evaluator")
end

function T:test_an_evaluator_that_supports_a_kind_that_does_not_exist_fails()
  fails(self, { supports_unknown = true }, "%[supports%] an unknown kind is not supported: answer false")
end

function T:test_an_evaluator_whose_supports_does_not_answer_a_boolean_fails()
  fails(self, { supports_number = true }, "%[supports%] supports%(\"[a-z_]+\"%) must return a boolean")
end

function T:test_an_evaluator_that_compiles_a_root_that_is_not_a_node_fails()
  fails(self, { accept_nil = true }, "%[compile%] a root that is not a node must be refused")
end

function T:test_an_evaluator_that_reports_the_wrong_missing_part_of_a_statement_fails()
  fails(self, { everything = true, wrong_missing = true }, "%[incomplete statement: insert without a source%] context%.missing")
end

function T:test_an_evaluator_that_refuses_an_incomplete_statement_with_a_plain_error_fails()
  fails(self, { everything = true, generic_check_error = true },
    "%[incomplete statement: insert without a source%] compile must call statement:check%(%) first and raise incomplete_statement")
end

function T:test_a_plan_does_not_depend_on_the_construction_order()
  -- two corpora built apart share no node: an evaluator whose plan depends on the identity of the nodes is caught
  local first, second = conformance.corpus(), conformance.corpus()
  self:assert_equal(#first, #second)
  local evaluator = reference.new({ everything = true })
  for index, entry in ipairs(first) do
    self:assert_false(rawequal(entry.root, second[index].root))
    self:assert_true(evaluator:compile(entry.root) == evaluator:compile(second[index].root), entry.name)
  end
  fails(self, { everything = true, iterate_with_pairs = true },
    "determinism: the same tree built twice must give equal plans")
  -- a tree of `options.trees` is built twice through its `build`
  local function build() return query.from(users):selection(users.id:equals(1)) end
  conformance.run(self, reference.new(), { trees = { { name = "built", root = build(), build = build } } })
  fails(self, { iterate_with_pairs = true, supported = nil, everything = true }, "determinism",
    { trees = { { name = "built", root = build(), build = build } } })
end

function T:test_a_failing_comparison_never_prints_a_bound_value()
  -- the corpus binds "m@x", "z", "a", "w" ...: none of them may reach the message of a failed assertion
  for _, options in ipairs({ { mutate = true }, { nondeterministic = true }, { duplicate_parameter = true }, { replace_parameter = true } }) do
    local err = fails(self, options, "")
    local text = tostring(err.message) .. tostring(err)
    for _, secret in ipairs({ '"m@x"', "m@x", '"w"' }) do
      self:assert_equal(nil, text:find(secret, 1, true), "a bound value is in the message of " .. next(options) .. ": " .. text:sub(1, 300))
    end
  end
end

-- The golden cases of `like` and of the collation run on an evaluator that has them ---------------------------------------------

function T:test_the_golden_cases_of_like_and_of_ordering_run_on_an_evaluator_that_has_them()
  local report = conformance.run(self, reference.new({ semantics = true }), { execute = reference.execute })
  self:assert_true(#report.golden_skipped >= 1)
  for _, skipped in ipairs(report.golden_skipped) do
    self:assert_true(skipped:find("(needs ", 1, true) ~= nil, "a case is skipped for another reason than a capability: " .. skipped)
  end
  self:assert_equal("(needs like_case_sensitive = false)", report.golden_skipped[1]:match("%(needs [^)]*%)"))
  self:assert_equal(#conformance.golden, report.golden_run + #report.golden_skipped)
  local count = 0
  for _, golden in ipairs(conformance.golden) do
    if golden.rule == "like" then count = count + 1 end
  end
  self:assert_true(count >= 8)
end

function T:test_an_evaluator_with_a_wrong_like_fails()
  fails(self, { semantics = true, like_ignores_escape = true }, "%[golden: like: the escape character makes %% literal%]",
    { execute = reference.execute })
end

-- Features of a kind (OQ-187) ------------------------------------------------------------------------------------------

function T:test_the_features_of_the_kinds_are_documented_immutable_data()
  self:assert_equal({ "inner", "left", "right", "full", "cross" }, { table.unpack(query.features.join) })
  self:assert_equal({ "all" }, { table.unpack(query.features.intersection) })
  self:assert_equal({ "default", "returning" }, { table.unpack(query.features.insert) })
  self:assert_equal({ "if_exists" }, { table.unpack(query.features.drop_index) })
  for kind in pairs(query.features) do self:assert_true(node.by_kind[kind] ~= nil, kind) end
  self:assert_error(function() query.features.join = {} end)
end

function T:test_used_features_names_what_a_node_uses_of_its_own()
  local other = query.relation("orders", { attribute_names = { "id", "user_id" } })
  local base = query.from(users)
  self:assert_equal({ "full" }, interface.used_features(base:full_join(query.from(other), users.id:equals(other.user_id))))
  self:assert_equal({ "inner" }, interface.used_features(base:join(query.from(other), users.id:equals(other.user_id))))
  local first = base:projection(users.id)
  local second = query.from(other):projection(other.id)
  self:assert_equal({ "all" }, interface.used_features(first:union_all(second)))
  self:assert_equal({}, interface.used_features(first:union(second)))
  local insert = query.insert(users, { "email" }):values({ query.default })
  self:assert_equal({ "default" }, interface.used_features(insert))
  self:assert_equal({ "default", "returning" }, interface.used_features(insert:returning(users.id)))
  self:assert_equal({ "returning" }, interface.used_features(query.delete(users):unrestricted():returning(users.id)))
  self:assert_equal({}, interface.used_features(query.delete(users):unrestricted()))
  self:assert_equal({ "if_exists" }, interface.used_features(query.definition.drop_index("ix", "t", { if_exists = true })))
  self:assert_equal({}, interface.used_features(base))
end

function T:test_the_corpus_has_a_tree_with_each_feature_and_a_tree_of_its_kind_without_it()
  local with, without = {}, {}
  for _, entry in ipairs(conformance.corpus()) do
    local stack = { entry.root }
    while #stack > 0 do
      local current = table.remove(stack)
      local used = {}
      for _, feature in ipairs(interface.used_features(current)) do
        used[feature] = true
        with[current.kind .. "." .. feature] = true
      end
      for _, feature in ipairs(query.features[current.kind] or {}) do
        if not used[feature] then without[current.kind .. "." .. feature] = true end
      end
      for _, child in ipairs(current:children()) do stack[#stack + 1] = child end
    end
  end
  for kind, names in pairs(query.features) do
    for _, feature in ipairs(names) do
      self:assert_true(with[kind .. "." .. feature], "no tree of the corpus uses " .. kind .. "." .. feature)
      -- the join types exclude each other: a tree of another type is the tree without it
      self:assert_true(without[kind .. "." .. feature], "no tree of the corpus holds a " .. kind .. " without " .. feature)
    end
  end
end

function T:test_the_reference_evaluator_answers_for_a_feature()
  local evaluator = reference.new({ everything = true, refuse_features = { ["join.full"] = true } })
  self:assert_true(evaluator:supports("join"))
  self:assert_true(evaluator:supports("join", "inner"))
  self:assert_false(evaluator:supports("join", "full"))
  self:assert_false(evaluator:supports("join", "nonsense"))
  self:assert_false(evaluator:supports("nonsense", "all"))
  self:assert_false(reference.new():supports("join", "inner"))  -- the small evaluator has no join
end

function T:test_an_evaluator_that_refuses_a_feature_passes_when_it_raises_with_the_feature()
  local report = conformance.run(self, reference.new({ everything = true,
    refuse_features = { ["join.full"] = true, ["intersection.all"] = true, ["insert.default"] = true, ["drop_index.if_exists"] = true } }))
  self:assert_equal(4, report.refused)
  self:assert_equal(report.trees, report.compiled + report.refused)
end

function T:test_an_evaluator_that_ignores_a_refused_feature_fails()
  fails(self, { everything = true, refuse_features = { ["join.full"] = true }, ignore_features = true },
    "unsupported feature: supports%(\"join\", \"full\"%) is false but compile accepted")
end

function T:test_a_refusal_of_a_feature_must_name_the_feature()
  fails(self, { everything = true, refuse_features = { ["returning"] = true, ["insert.returning"] = true }, feature_without_context = true },
    "unsupported feature: context%.kind and context%.feature must name a feature")
end

function T:test_an_evaluator_that_supports_an_unknown_feature_fails()
  fails(self, { everything = true, supports_unknown_feature = true }, "an unknown feature of")
end

function T:test_an_evaluator_that_supports_a_feature_of_a_refused_kind_fails()
  fails(self, { supported = {}, supports_feature_of_refused_kind = true }, "a feature of a refused kind is refused")
end

function T:test_a_supported_feature_that_compile_refuses_fails()
  local Refuser = core.class("FeatureRefuser", reference.Evaluator)
  function Refuser:compile(root)
    error(query.UnsupportedNodeError("refused", { context = { kind = "join", feature = "full" } }))
  end
  core.finalise(Refuser)
  self:assert_error(function() conformance.run(self, Refuser({ everything = true })) end,
    "every kind and feature is supported but compile raised")
end

-- The data of the suite -------------------------------------------------------------------------------------------------

function T:test_the_corpus_has_a_tree_for_every_node_kind()
  local seen = {}
  for _, entry in ipairs(conformance.corpus()) do
    local stack = { entry.root }
    while #stack > 0 do
      local current = table.remove(stack)
      seen[current.kind] = true
      for _, child in ipairs(current:children()) do stack[#stack + 1] = child end
    end
  end
  for kind in pairs(node.by_kind) do self:assert_true(seen[kind], "no tree of the corpus holds the kind " .. kind) end
end

function T:test_the_golden_cases_state_a_rule_a_tree_and_the_expected_identifiers()
  self:assert_true(#conformance.golden >= 20)
  local rules = {}
  for _, golden in ipairs(conformance.golden) do
    self:assert_true(type(golden.name) == "string" and type(golden.rule) == "string")
    self:assert_true(node.is_node(golden.root))
    self:assert_true(type(golden.sources) == "table" and type(golden.expected) == "table")
    rules[golden.rule] = true
  end
  for _, rule in ipairs({ "comparison with NULL is unknown", "negation of unknown is unknown", "conjunction", "disjunction",
    "is_null", "like", "collation", "like_case_sensitive" }) do
    self:assert_true(rules[rule], "no golden case for " .. rule)
  end
end

function T:test_the_truth_tables_are_those_of_the_three_valued_logic()
  local tables = conformance.truth_tables
  local values = { "true", "false", "unknown" }
  for _, p in ipairs(values) do
    for _, q in ipairs(values) do
      self:assert_equal(tables.conjunction[q][p], tables.conjunction[p][q])
      self:assert_equal(tables.disjunction[q][p], tables.disjunction[p][q])
      -- De Morgan holds in the three-valued logic of ISO/IEC 9075
      self:assert_equal(tables.negation[tables.conjunction[p][q]], tables.disjunction[tables.negation[p]][tables.negation[q]])
    end
  end
  self:assert_equal("unknown", tables.negation.unknown)
  self:assert_equal("false", tables.conjunction.unknown["false"])
  self:assert_equal("true", tables.disjunction.unknown["true"])
end

function T:test_the_suite_does_not_change_the_trees_of_its_corpus()
  local first = conformance.corpus()
  local before = first[1].root:describe({ values = true })
  conformance.run(self, reference.new())
  self:assert_equal(before, first[1].root:describe({ values = true }))
end
return T
