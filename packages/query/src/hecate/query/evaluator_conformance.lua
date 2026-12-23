-- The conformance suite of evaluators (ADR 0036). Another package calls it from its own tests:
--
--   local conformance = require("hecate.query.evaluator_conformance")
--   function T:test_conforms() conformance.run(self, MyEvaluator(), { execute = run_a_plan }) end
--
-- It takes the test case (`hecate.test.Case`) as its first argument and uses only `case:assert_true`, `case:assert_equal` and
-- `case:fail`, so that `query` does not depend on `hecate.test`.
global <const> require, type, ipairs, pairs, pcall, next, tostring, table

local core = require("hecate.core")
local query = require("hecate.query")
local node = require("hecate.query.node")
local interface = require("hecate.query.evaluator_interface")
local golden_data = require("hecate.query.evaluator_golden")

--- A golden case of the reference semantics (ADR 0036): a tree over the relation `t`, the tuples of the sources it reads and
--- the identifiers (`id`) of the tuples that it keeps, in order. An attribute that a tuple does not hold is NULL.
---@class hecate.query.GoldenCase
---@field name string  what the case shows
---@field rule string  the rule of the reference semantics it tests
---@field root hecate.query.Node  the tree to compile
---@field sources table<string, table[]>  the tuples of each relation, by relation name; a tuple is a table by attribute name
---@field expected integer[]  the `id` of each tuple of the result, in order
---@field requires? table<string, any>  capabilities the evaluator must report for the case to apply

--- The options of `run`.
---@class hecate.query.ConformanceOptions
---@field execute? fun(plan: hecate.query.Plan, sources: table<string, table[]>): table[]  runs a plan over the tuples of the
---  sources and returns the tuples of the result (each with its `id`); without it the golden cases are not run (an SQL
---  translator cannot execute a plan)
---@field plans_equal? fun(first: hecate.query.Plan, second: hecate.query.Plan): boolean  compares two plans of one tree; `==` by
---  default (a plan that holds closures needs its own comparison)
---@field trees? { name: string, root: hecate.query.Node, build?: fun(): hecate.query.Node }[]  more trees to check, after the
---  corpus of the suite; `build`, when given, makes the same tree again with no node shared with `root`, and the plan of that
---  tree must equal the plan of `root` (the corpus of the suite is checked that way too)
---@field compile_options? table  given to `compile` as its second argument
---@field parameter_order? "walk"  an optional check: `"walk"` demands that `plan.parameters` follow the depth-first, left-to-right
---  walk of the tree (what an evaluator with numbered placeholders, or one over lists, does). Without it the suite checks that
---  every parameter of the tree is bound exactly once, in the order that the evaluator documents (ADR 0036, amendment of
---  2026-12-21): a positional dialect binds in the order of the text, which is not the order of the walk

--- What `run` checked.
---@class hecate.query.ConformanceReport
---@field trees integer  how many trees were checked
---@field compiled integer  how many of them the evaluator compiled
---@field refused integer  how many of them it refused with `UnsupportedNodeError` (a kind or a feature)
---@field golden_run integer  how many golden cases ran
---@field golden_skipped string[]  the names of the golden cases that did not run, with the reason

--- The conformance suite of evaluators: `run`, and the data it uses (`golden`, `truth_tables`, `corpus`).
---@class hecate.query.evaluator_conformance
local M = {}

--- The golden cases of the reference semantics, as data: comparison with NULL is unknown, a selection keeps only true,
--- conjunction, disjunction and negation follow three-valued logic, `is_null`, the pattern language of `like`, and the cases
--- that depend on a capability (`requires`). Read it to implement or to document an evaluator.
---@type hecate.query.GoldenCase[]
M.golden = golden_data.cases

--- The truth tables of the three-valued logic used by the golden cases, as data: `conjunction[p][q]`, `disjunction[p][q]` and
--- `negation[p]`, with the values `"true"`, `"false"` and `"unknown"`.
---@type table
M.truth_tables = golden_data.truth_tables

--- The corpus of trees that `run` compiles: at least one tree per node kind and one per feature
--- of `query.features`, each without the other features where the builders allow it.
---@type fun(): { name: string, root: hecate.query.Node }[]
M.corpus = golden_data.corpus

--- Walks `root` in the order of `children()` (depth first, left to right), sub-queries included, and returns the kinds found
--- (once each, in first-seen order) and the values of the `parameter` nodes, in order. This is the oracle: it does not use the
--- walk of `evaluator_interface`, so that a defect there is caught.
---@param root hecate.query.Node
---@return string[] kinds
---@return any[] parameters
---@return hecate.query.Node[] nodes
---@return { kind: string, feature: string }[] used  the features (`query.features`) that the nodes use, once each
local function survey(root)
  local kinds, seen, parameters, nodes, used, seen_feature = {}, {}, {}, {}, {}, {}
  local stack, top = { root }, 1
  while top > 0 do
    local current = stack[top] --[[@as any]]
    stack[top] = nil
    top = top - 1
    nodes[#nodes + 1] = current
    if not seen[current.kind] then
      seen[current.kind] = true
      kinds[#kinds + 1] = current.kind
    end
    if current.kind == "parameter" then parameters[#parameters + 1] = current.value end
    for _, feature in ipairs(interface.used_features(current)) do
      local key = current.kind .. "." .. feature
      if not seen_feature[key] then
        seen_feature[key] = true
        used[#used + 1] = { kind = current.kind, feature = feature }
      end
    end
    local children = current:children()
    for index = #children, 1, -1 do
      top = top + 1
      stack[top] = children[index]
    end
  end
  return kinds, parameters, nodes, used
end

--- A fingerprint of a tree that shows a change: its text with the values, and whether any node or list was written to
--- behind the back of its frozen proxy (`next` is raw: an immutable value is an empty proxy).
---@param nodes hecate.query.Node[]
---@return string
local function fingerprint(nodes)
  local parts = {}
  for _, current in ipairs(nodes) do
    parts[#parts + 1] = next(current) == nil and "." or "!"
    for _, name in ipairs(current.field_names) do
      local value = current[name]
      if type(value) == "table" and core.is_instance_of(value, node.NodeList) and next(value) ~= nil then parts[#parts + 1] = "!" end
    end
  end
  return nodes[1]:describe({ values = true }) .. table.concat(parts)
end

local function copy_rows(rows)
  local copy = {}
  for index, row in ipairs(rows) do
    local tuple = {}
    for key, value in pairs(row) do tuple[key] = value end
    copy[index] = tuple
  end
  return copy
end

local function describe_error(err)
  if type(err) == "table" and err.message then return tostring(err.message) end
  return tostring(err)
end

--- Whether two plans of one tree are equal: `options.plans_equal`, else `==`.
local function same_plan(options, first, second)
  if options.plans_equal then return options.plans_equal(first, second) end
  return first == second
end

--- Checks that `bound` holds the same values as `expected`, the same number of times each (a multiset: the order is not
--- compared), so that no value is added or dropped. It reports counts only, never a value: a bound value can be a secret.
local function check_same_values(case, label, expected, bound)
  local balance = {}
  for _, value in ipairs(expected) do balance[value] = (balance[value] or 0) + 1 end
  local added, dropped = 0, 0
  for _, value in ipairs(bound) do
    local count = balance[value] or 0
    if count > 0 then balance[value] = count - 1 else added = added + 1 end
  end
  for _, count in pairs(balance) do dropped = dropped + count end
  case:assert_true(added == 0 and dropped == 0,
    ("%s parameter binding: the bound values must be those of the parameter nodes, none added and none dropped (%d added, %d dropped)")
      :format(label, added, dropped))
end

--- Runs the checks on one tree. `apart` is the same tree built a second time, sharing no node with it (or `nil`). A failing
--- comparison never prints the trees or the bound values: a bound value can be a secret.
local function check_tree(case, evaluator, entry, options, report, apart)
  local label = ("[%s]"):format(entry.name)
  local root = entry.root
  local kinds, expected_parameters, nodes, used = survey(root)
  local unsupported, is_unsupported = {}, {}
  for _, kind in ipairs(kinds) do
    if not evaluator:supports(kind) then
      unsupported[#unsupported + 1] = kind
      is_unsupported[kind] = true
    end
  end
  -- a feature of a kind that the evaluator handles but refuses in part (the features of an unsupported kind are moot)
  local refused_features, is_refused_feature = {}, {}
  for _, entry in ipairs(used) do
    if not is_unsupported[entry.kind] and not evaluator:supports(entry.kind, entry.feature) then
      refused_features[#refused_features + 1] = entry
      is_refused_feature[entry.kind .. "." .. entry.feature] = true
    end
  end
  local before = fingerprint(nodes)
  local ok, result = pcall(evaluator.compile, evaluator, root, options.compile_options)
  ---@cast result any
  case:assert_true(before == fingerprint(nodes), label .. " mutation: compile changed the tree")
  report.trees = report.trees + 1

  if #unsupported > 0 then
    case:assert_true(not ok, ("%s unsupported kind: supports(%q) is false but compile accepted the tree: it ignored the node")
      :format(label, unsupported[1]))
    local refusal = core.is_instance_of(result, query.UnsupportedNodeError)
    case:assert_true(refusal, ("%s unsupported kind: compile must raise UnsupportedNodeError, got %s"):format(label,
      describe_error(result)))
    local kind = result.context and result.context.kind
    local feature = result.context and result.context.feature
    -- the refusal names a kind the evaluator refuses, or a feature that it refuses in a kind that it handles
    local named = type(kind) == "string" and (is_unsupported[kind] or
      (type(feature) == "string" and is_refused_feature[kind .. "." .. feature] == true))
    case:assert_true(named,
      ("%s unsupported kind: context.kind must be a kind of the tree that supports() refuses, got %s"):format(label, tostring(kind)))
    report.refused = report.refused + 1
    return
  end

  if #refused_features > 0 then
    local first = refused_features[1]
    case:assert_true(not ok, ("%s unsupported feature: supports(%q, %q) is false but compile accepted the tree: it ignored the feature")
      :format(label, first.kind, first.feature))
    case:assert_true(core.is_instance_of(result, query.UnsupportedNodeError),
      ("%s unsupported feature: compile must raise UnsupportedNodeError, got %s"):format(label, describe_error(result)))
    local kind = result.context and result.context.kind
    local feature = result.context and result.context.feature
    case:assert_true(type(kind) == "string" and type(feature) == "string" and is_refused_feature[kind .. "." .. feature] == true,
      ("%s unsupported feature: context.kind and context.feature must name a feature of the tree that supports() refuses, got %s and %s")
        :format(label, tostring(kind), tostring(feature)))
    report.refused = report.refused + 1
    return
  end

  case:assert_true(ok, ("%s supports() agrees with compile: every kind and feature is supported but compile raised %s"):format(label,
    describe_error(result)))
  report.compiled = report.compiled + 1
  case:assert_true(core.is_instance_of(result, query.Plan), label .. " compile must return a hecate.query.Plan")
  case:assert_equal(evaluator:name(), result.evaluator, label .. " plan.evaluator must be the name of the evaluator")
  case:assert_true(#expected_parameters == #result.parameters,
    ("%s parameter binding: one bound value per parameter node, each exactly once (%d nodes, %d values)"):format(label,
      #expected_parameters, #result.parameters))
  check_same_values(case, label, expected_parameters, result.parameters)
  if options.parameter_order == "walk" then
    for index, value in ipairs(expected_parameters) do
      case:assert_true(value == result.parameters[index],
        ("%s parameter order: parameter %d must be the value of the %d-th parameter node of the walk"):format(label, index, index))
    end
  end
  local ok_again, again = pcall(evaluator.compile, evaluator, root, options.compile_options)
  case:assert_true(ok_again, ("%s determinism: the second compile raised %s"):format(label, describe_error(again)))
  case:assert_true(same_plan(options, result, again), label .. " determinism: compiling the same tree twice must give equal plans")
  if apart ~= nil then
    local ok_apart, other = pcall(evaluator.compile, evaluator, apart, options.compile_options)
    case:assert_true(ok_apart, ("%s determinism: compiling the same tree built apart raised %s"):format(label, describe_error(other)))
    case:assert_true(same_plan(options, result, other), label ..
      " determinism: the same tree built twice must give equal plans (a plan must not depend on the identity of the nodes or on the order of pairs)")
  end
  case:assert_true(before == fingerprint(nodes), label .. " mutation: compile changed the tree")
end

--- Runs the golden cases that the evaluator can run.
local function run_golden(case, evaluator, options, report)
  local capabilities = evaluator:capabilities()
  for _, golden in ipairs(M.golden) do
    local label = ("[golden: %s]"):format(golden.name)
    local skipped
    for key, wanted in pairs(golden.requires or {}) do
      if capabilities[key] ~= wanted then skipped = ("%s (needs %s = %s)"):format(golden.name, key, tostring(wanted)) end
    end
    if not skipped then
      local kinds, _, _, used = survey(golden.root)
      for _, kind in ipairs(kinds) do
        if not evaluator:supports(kind) then skipped = ("%s (kind %s is not supported)"):format(golden.name, kind) end
      end
      for _, entry in ipairs(used) do
        if not skipped and evaluator:supports(entry.kind) and not evaluator:supports(entry.kind, entry.feature) then
          skipped = ("%s (feature %s of %s is not supported)"):format(golden.name, entry.feature, entry.kind)
        end
      end
    end
    if skipped then
      report.golden_skipped[#report.golden_skipped + 1] = skipped
    else
      local sources = {}
      for name, rows in pairs(golden.sources) do sources[name] = copy_rows(rows) end
      local plan = evaluator:compile(golden.root, options.compile_options)
      local ran, tuples = pcall(options.execute, plan, sources)
      case:assert_true(ran, ("%s execute raised %s"):format(label, describe_error(tuples)))
      local identifiers = {}
      for index, tuple in ipairs(tuples) do identifiers[index] = tuple.id end
      case:assert_equal(golden.expected, identifiers, ("%s rule: %s"):format(label, golden.rule))
      report.golden_run = report.golden_run + 1
    end
  end
end

--- Runs the conformance suite against `evaluator` (ADR 0036) and returns what it checked. It checks that the evaluator
--- declares `hecate.query.Evaluator`, has a name and reports every required capability with a valid value; that `supports`
--- agrees with `compile` on a corpus with at least one tree per node kind and per feature of `query.features` (an unsupported
--- kind raises `UnsupportedNodeError` with `context.kind`, an unsupported feature of a supported kind the same with also
--- `context.feature`, and neither is ever ignored; a tree whose kinds and features are all supported must compile); that the bound values of a plan are those of the `parameter` nodes in the
--- order that it documents, each exactly once (same values, none added, none dropped; `options.parameter_order = "walk"` also demands the order of the walk); that compiling twice, and compiling the same tree built twice, give equal plans; that the tree is not changed; that an
--- incomplete statement is refused with `incomplete_statement` (an evaluator that does not support its kind may refuse it with
--- `UnsupportedNodeError` instead, but one that supports it must call `check`); and, when `options.execute` is given, the golden cases of the reference semantics.
---
--- Failures are assertions of `case`, whose message starts with the part of the contract it breaks.
--- Complexity: time O(n * d), space O(1)
--- n number of nodes of the trees checked (the corpus of the suite and `options.trees`)
--- d depth of the deepest of those trees
---@param case table  the test case (`hecate.test.Case`) that receives the assertions
---@param evaluator hecate.query.Evaluator
---@param options? hecate.query.ConformanceOptions
---@return hecate.query.ConformanceReport report
function M.run(case, evaluator, options)
  options = options or {}
  case:assert_true(options.parameter_order == nil or options.parameter_order == "walk",
    "[options] parameter_order must be nil or \"walk\"")
  local report = { trees = 0, compiled = 0, refused = 0, golden_run = 0, golden_skipped = {} }

  case:assert_true(core.implements(evaluator, interface.Evaluator),
    "[interface] the evaluator must declare hecate.query.Evaluator in the `implements` option of its class")
  local name = evaluator:name()
  case:assert_true(type(name) == "string" and name ~= "", "[interface] name() must return a non-empty string")

  local capabilities = evaluator:capabilities()
  local valid, problem = interface.check_capabilities(capabilities)
  case:assert_true(valid, "[capabilities] " .. tostring(problem))

  case:assert_true(evaluator:supports("no_such_kind") == false, "[supports] an unknown kind is not supported: answer false")
  for kind in pairs(node.by_kind) do
    case:assert_true(type(evaluator:supports(kind)) == "boolean", ("[supports] supports(%q) must return a boolean"):format(kind))
  end
  case:assert_true(evaluator:supports("no_such_kind", "all") == false, "[supports] an unknown kind has no feature: answer false")
  for kind, names in pairs(interface.features) do
    case:assert_true(evaluator:supports(kind, "no_such_feature") == false,
      ("[supports] an unknown feature of %q is not supported: answer false"):format(kind))
    for _, feature in ipairs(names --[[@as string[] ]]) do
      local answer = evaluator:supports(kind, feature)
      case:assert_true(type(answer) == "boolean", ("[supports] supports(%q, %q) must return a boolean"):format(kind, feature))
      case:assert_true(answer == false or evaluator:supports(kind) == true,
        ("[supports] supports(%q, %q) is true but supports(%q) is false: a feature of a refused kind is refused"):format(kind, feature, kind))
    end
  end

  local ok_root = pcall(evaluator.compile, evaluator, nil, options.compile_options)
  case:assert_true(not ok_root, "[compile] a root that is not a node must be refused")

  local corpus, again = M.corpus(), M.corpus()
  for index, entry in ipairs(corpus) do check_tree(case, evaluator, entry, options, report, again[index].root) end
  for _, entry in ipairs(options.trees or {}) do
    check_tree(case, evaluator, entry, options, report, entry.build and entry.build() or nil)
  end

  for _, entry in ipairs(golden_data.incomplete()) do
    local label = ("[incomplete statement: %s]"):format(entry.name)
    local ok, err = pcall(evaluator.compile, evaluator, entry.root, options.compile_options)
    ---@cast err any
    case:assert_true(not ok, label .. " compile must refuse it after statement:check()")
    local incomplete = core.is_instance_of(err, query.InvalidExpressionError) and err.context.reason == "incomplete_statement"
    if incomplete then
      case:assert_equal(entry.missing, err.context.missing, label .. " context.missing")
    elseif evaluator:supports(entry.kind) then
      case:fail(("%s compile must call statement:check() first and raise incomplete_statement, got %s"):format(label,
        describe_error(err)))
    else
      case:assert_true(core.is_instance_of(err, query.UnsupportedNodeError),
        label .. " an unsupported kind raises UnsupportedNodeError (or incomplete_statement, when check runs first)")
    end
  end

  if options.execute then run_golden(case, evaluator, options, report) end
  return report
end

return M
