---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- What the review of the redesign asked to pin: the size of a walk, the statements that restrict nothing, bounded messages,
-- the attribute namespace, the text of raw fragments, closed relations in statements, deterministic errors, the order of
-- operators and the absence of operator overloading.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local node_module = require("hecate.query.node")
local interface = require("hecate.query.evaluator_interface")
local T = test.Case("HardeningTest")

local EXPRESSION, NAME = query.InvalidExpressionError, query.InvalidNameError
local types = query.definition.types
local define = query.definition.attribute_definition

local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local orders = query.relation("orders", { attribute_names = { "id", "user_id", "total" } })

-- The size of a walk is bounded (CWE-407) ------------------------------------------------------------------------------

function T:test_the_weight_of_a_node_counts_every_occurrence_of_a_shared_node()
  self:assert_equal(1, users.id.weight)
  local p = users.id:equals(1)
  self:assert_equal(3, p.weight)
  local both = p:conjunction(p)
  self:assert_equal(7, both.weight)
  self:assert_equal(5, query.from(users):selection(users.id:equals(1)).weight)
  local visits = 0
  interface.walk_all(both, function() visits = visits + 1 end)
  self:assert_equal(both.weight, visits)
end

function T:test_a_tree_that_shares_nodes_is_refused_when_its_walk_would_be_too_large_and_it_does_not_hang()
  local p = users.id:equals(1)
  local repeats = 0
  local err = raises(self, EXPRESSION, "too_large", function()
    for _ = 1, 40 do
      repeats = repeats + 1
      p = p:conjunction(p)
    end
  end)
  self:assert_equal(1000000, err.context.limit)
  -- the weight doubles at each repeat: the refusal comes at the 20th, long before the 40th (no wall-clock bound, which a
  -- slow runner would turn into a flaky test)
  self:assert_true(repeats <= 21, "refused after " .. repeats .. " repeats")
end

function T:test_every_walk_of_a_tree_that_shares_nodes_visits_exactly_its_weight()
  local p = users.id:equals(1)
  for _ = 1, 15 do p = p:conjunction(p) end
  self:assert_true(p.weight <= 1000000, tostring(p.weight))
  local selection = query.from(users):selection(p)
  local visits = 0
  interface.walk_all(selection, function() visits = visits + 1 end)
  node_module.walk(selection, function() end)
  node_module.find_kind(selection, "aggregate")
  self:assert_equal(selection.weight, visits)
  -- and the checks of the builders that walk the predicate
  query.delete(users):where(p)
  query.definition.check(query.relation("t").a:equals(1):conjunction(query.relation("t").b:equals(2)))
end

function T:test_a_large_list_that_is_legitimate_still_builds()
  local items = {}
  for index = 1, 10000 do items[index] = index end
  local list = users.id:in_list(items)
  self:assert_equal(10002, list.weight)
  local selection = query.from(users):selection(list)
  self:assert_equal(10004, selection.weight)
  raises(self, EXPRESSION, "reserved_field", function() query.nodes.Attribute({ qualifier = "a", name = "b", weight = 1 }) end)
end

-- A statement that restricts nothing -----------------------------------------------------------------------------------

function T:test_where_refuses_a_boolean_literal_and_points_to_unrestricted()
  for _, build in ipairs({ query.update(users, { active = false }), query.delete(users) }) do
    for label, predicate in pairs({
      ["true"] = true, ["false"] = false, parameter = query.parameter(true),
      conjunction = query.conjunction(true, true), disjunction = query.disjunction(true, false),
      nested_list = query.conjunction({ true, query.parameter(false) }),
    }) do
      local err = raises(self, EXPRESSION, "constant_predicate", function() return build:where(predicate) end)
      self:assert_true(err.message:find("unrestricted()", 1, true) ~= nil, label .. ": " .. err.message)
    end
    -- what reads the tuples is accepted, also next to a literal
    self:assert_equal("conjunction", build:where(query.conjunction(true, users.id:equals(1))).predicate.kind)
    self:assert_equal("attribute", build:where(users.active).predicate.kind)
    self:assert_equal(true, build:unrestricted().covers_all)
  end
end

function T:test_check_tests_unrestricted_against_true_and_not_its_truthiness()
  local update = query.update(users, { active = false })
  local forged = query.nodes.Update({ relation = query.from(users), assignments = update.assignments, covers_all = "yes" })
  raises(self, EXPRESSION, "incomplete_statement", function() forged:check() end)
  local forged_delete = query.nodes.Delete({ relation = query.from(users), covers_all = 1 })
  raises(self, EXPRESSION, "incomplete_statement", function() forged_delete:check() end)
  self:assert_true(rawequal(update:unrestricted(), update:unrestricted():check()) or update:unrestricted():check().covers_all)
end

-- Statements check the attribute names of a closed relation ---------------------------------------------------------

function T:test_insert_and_update_refuse_an_attribute_that_a_closed_relation_does_not_declare()
  local err = raises(self, NAME, "unknown_attribute", function() return query.insert(users, { "email", "emial" }) end)
  self:assert_true(err.message:find("id, email, active", 1, true) ~= nil, err.message)
  raises(self, NAME, "unknown_attribute", function() return query.update(users, { emial = "x" }) end)
  raises(self, NAME, "unknown_attribute", function()
    return query.update(query.relation("users", { alias = "u", attribute_names = { "id" } }), { email = "x" })
  end)
  self:assert_equal(2, #query.insert(users, { "email", "active" }).attribute_names)
  self:assert_equal("email", query.update(users, { email = "x" }).assignments[1].name)
  -- an open relation declares nothing, so it accepts any name
  local open = query.relation("anything")
  self:assert_equal(1, #query.insert(open, { "whatever" }).attribute_names)
  self:assert_equal("whatever", query.update(open, { whatever = 1 }).assignments[1].name)
end

function T:test_unknown_attribute_is_an_invalid_name_error_wherever_it_is_raised()
  local id = define("id", types.integer)
  local from_namespace = self:assert_error(function() return users.nope end)
  local from_definition = self:assert_error(function()
    query.definition.create_relation("t", id, query.definition.primary_key({ "nope" }))
  end)
  local from_statement = self:assert_error(function() query.insert(users, { "nope" }) end)
  for _, err in ipairs({ from_namespace, from_definition, from_statement }) do
    self:assert_true(core.is_instance_of(err, NAME), tostring(err))
    self:assert_equal("unknown_attribute", err.context.reason)
  end
end

-- Messages are bounded and quoted ------------------------------------------------------------------------------------

function T:test_a_message_never_echoes_a_long_string_of_the_caller_in_full_or_unquoted()
  local long = string.rep("Q", 300) .. "\nnext line"
  local function check(label, fn, class, reason)
    local err = raises(self, class or EXPRESSION, reason, fn)
    local text = err.message .. " " .. tostring(err.context.value) .. " " .. tostring(err.context.option)
    self:assert_equal(nil, text:find(string.rep("Q", 40), 1, true), label .. ": " .. text:sub(1, 200))
    self:assert_equal(nil, text:find("\n", 1, true), label)
  end
  check("limit", function() query.from(users):limit(long) end, nil, "invalid_count")
  check("offset", function() query.from(users):offset(long) end, nil, "invalid_count")
  check("nulls", function() users.id:ascending(long) end, nil, "invalid_nulls_order")
  check("on_delete", function()
    query.definition.foreign_key({ "a" }, "t", { "b" }, { on_delete = long })
  end, nil, "invalid_action")
  check("on_update", function()
    query.definition.foreign_key({ "a" }, "t", { "b" }, { on_update = long })
  end, nil, "invalid_action")
  check("precision", function() types.decimal(long) end, nil, "invalid_data_type")
  check("scale", function() types.decimal(10, long) end, nil, "invalid_data_type")
  check("length", function() types.varchar(long) end, nil, "invalid_data_type")
  check("array key", function() users.id:in_list({ 1, [long] = 2 }) end, nil, "missing_operand")
  check("update key", function() query.update(users, { [{}] = 1, [long] = 2 }) end, nil, "invalid_operand")
  check("option", function() query.relation("t", { [long] = 1 }) end, nil, "unknown_option")
  check("name", function() query.relation(long) end, NAME, "invalid_name")
  check("raw", function() query.raw(long .. "\255") end, nil, "invalid_text")
  -- a short value is quoted, so a quote or a line break in it cannot forge a line
  local err = raises(self, EXPRESSION, "unknown_option", function() query.relation("t", { ["a\"b"] = 1 }) end)
  self:assert_true(err.message:find('"a\\x22b"', 1, true) ~= nil, err.message)
  -- a refused value is shown as its type, never through its `__tostring`
  err = raises(self, EXPRESSION, "invalid_count", function()
    query.from(users):limit(setmetatable({}, { __tostring = function() return "SECRET" end }))
  end)
  self:assert_equal(nil, err.message:find("SECRET", 1, true))
  self:assert_true(err.message:find("got a table", 1, true) ~= nil, err.message)
end

-- The attribute namespace ----------------------------------------------------------------------------------------------

function T:test_a_namespace_hides_its_metatable_and_cannot_be_given_another()
  for _, namespace in ipairs({ users, query.relation("open"), query.relation(query.from(users):distinct(), { alias = "d" }) }) do
    self:assert_equal(false, getmetatable(namespace))
    self:assert_false((pcall(setmetatable, namespace, {})))
    self:assert_equal("table", type(namespace))
  end
end

function T:test_a_key_that_is_not_a_string_reads_nil_and_a_string_key_is_still_validated()
  local open = query.relation("open")
  for _, key in ipairs({ 1, 0, -1, 2.5, true, false }) do
    self:assert_equal(nil, open[key])
    self:assert_equal(nil, users[key])
  end
  self:assert_equal(nil, open[{}])
  self:assert_equal(nil, open[print])
  raises(self, NAME, "invalid_name", function() return open[""] end)
  raises(self, NAME, "invalid_name", function() return open["a\nb"] end)
  raises(self, NAME, "unknown_attribute", function() return users.nope end)
end

local function every_name()
  local names, seen = {}, {}
  local function add(name)
    if type(name) == "string" and not seen[name] and name ~= "" then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  for _, class in ipairs({ query.nodes.Relation, query.QueryExpression, query.Node }) do
    for key in pairs(class) do add(key) end
  end
  for _, name in ipairs({ "init", "join", "new", "class", "__class", "__call", "__eq", "__len", "__metatable", "__gc", "__close",
    "__index", "__newindex", "__mode", "__pairs", "__name", "__tostring", "__lt", "__le", "__concat", "__add", "__unm", "__mul",
    "__div", "__mod", "__idiv", "__band", "__bor", "__bxor", "__shl", "__shr", "__bnot", "__sub", "__pow", "__is", "kind",
    "name", "limit", "children", "accept", "describe", "field_names", "depth", "weight", "is_query", "is_statement" }) do
    add(name)
  end
  table.sort(names)
  return names
end

function T:test_every_key_of_the_node_classes_and_every_metamethod_name_is_an_attribute()
  local names = every_name()
  self:assert_true(#names > 60, tostring(#names))
  local open = query.relation("open")
  local closed = query.relation("closed", { attribute_names = names })
  for _, name in ipairs(names) do
    for _, namespace in ipairs({ open, closed }) do
      local attribute = namespace[name]
      self:assert_equal("attribute", attribute.kind, name)
      self:assert_equal(name, attribute.name, name)
      self:assert_true(rawequal(attribute, namespace[name]), name)
    end
  end
  -- also as an operand and inside a join condition
  local left = query.relation("left", { attribute_names = names })
  local right = query.relation("right")
  for _, name in ipairs(names) do
    local joined = query.from(left):join(right, left[name]:equals(right[name]))
    self:assert_equal(name, joined.on.left.name, name)
    self:assert_equal(name, joined.on.right.name, name)
  end
  local selected = query.from(left):selection(left.join:equals(1)):projection(left.init, left.__eq)
  self:assert_equal("join", selected.input.predicate.left.name)
  self:assert_equal("__eq", selected.items[2].name)
end

-- The text of a raw fragment -----------------------------------------------------------------------------------------------

function T:test_a_raw_fragment_and_a_raw_definition_refuse_invalid_utf8_and_a_huge_text()
  for _, build in ipairs({ query.raw, query.definition.raw_definition }) do
    raises(self, EXPRESSION, "invalid_text", function() return build("select \xff") end)
    raises(self, EXPRESSION, "invalid_text", function() return build("\xed\xa0\x80") end)
    raises(self, EXPRESSION, "invalid_text", function() return build(string.rep("a", 65537)) end)
    raises(self, EXPRESSION, "invalid_text", function() return build("a\0b") end)
    raises(self, EXPRESSION, "invalid_text", function() return build("") end)
    raises(self, EXPRESSION, "invalid_text", function() return build(5) end)
    self:assert_equal(65536, #build(string.rep("a", 65536)).text)
    self:assert_equal("naïve π", build("naïve π").text)
  end
end

-- Deterministic errors -----------------------------------------------------------------------------------------------------------

function T:test_the_option_that_an_error_reports_is_the_smallest_whatever_the_order_of_the_table()
  local function reported(options)
    return self:assert_error(function() query.relation("t", options) end).context.option
  end
  self:assert_equal('"alpha"', reported({ zeta = 1, alpha = 2 }))
  self:assert_equal('"alpha"', reported({ alpha = 2, zeta = 1 }))
  for _ = 1, 20 do
    local options = {}
    for _, key in ipairs({ "m", "z", "b", "x", "c", "q", "a2", "a1" }) do options[key] = true end
    self:assert_equal('"a1"', reported(options))
  end
  -- and a reserved field of a forged node
  for _ = 1, 20 do
    local err = self:assert_error(function()
      query.nodes.Distinct({ input = query.from(users), kind = "x", weight = 1, depth = 1, is_query = true })
    end)
    self:assert_equal("depth", err.context.field)
  end
end

-- The shape of the operators ------------------------------------------------------------------------------------------------------

function T:test_two_selections_wrap_and_the_parameters_are_numbered_a_then_b()
  local q = query.from(users):selection(users.id:equals("a")):selection(users.email:equals("b"))
  self:assert_equal("selection", q.kind)
  self:assert_equal("selection", q.input.kind)
  self:assert_equal("relation", q.input.input.kind)
  self:assert_equal("a", q.input.predicate.right.value)
  self:assert_equal("b", q.predicate.right.value)
  local values = {}
  interface.walk_all(q, function(current) if current.kind == "parameter" then values[#values + 1] = current.value end end)
  self:assert_equal({ "a", "b" }, values)
end

function T:test_in_query_numbers_the_operand_before_the_sub_query()
  local inner = query.from(orders):selection(orders.total:equals("inner")):projection(orders.user_id)
  local predicate = query.parameter("outer"):in_query(inner)
  local values = {}
  interface.walk_all(predicate, function(current) if current.kind == "parameter" then values[#values + 1] = current.value end end)
  self:assert_equal({ "outer", "inner" }, values)
  local shallow = {}
  node_module.walk(predicate, function(current) if current.kind == "parameter" then shallow[#shallow + 1] = current.value end end)
  self:assert_equal({ "outer" }, shallow)
end

-- No operator overloading ---------------------------------------------------------------------------------------------------------

function T:test_an_attribute_is_not_a_number_and_not_a_string_in_lua()
  local id = users.id
  self:assert_error(function() return id + 1 end)
  self:assert_error(function() return 1 + id end)
  self:assert_error(function() return id - 1 end)
  self:assert_error(function() return id * 2 end)
  self:assert_error(function() return id / 2 end)
  self:assert_error(function() return id % 2 end)
  self:assert_error(function() return -id end)
  self:assert_error(function() return id < id end)
  self:assert_error(function() return id <= id end)
  self:assert_error(function() return id > 1 end)
  self:assert_error(function() return id .. "x" end)
  self:assert_error(function() return "x" .. id end)
  local metatable = getmetatable(id)
  for _, name in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__unm", "__concat", "__lt", "__le", "__call", "__len" }) do
    self:assert_equal(nil, metatable[name], name)
  end
  -- the length of a node or of a namespace is 0 (a table with no array part), never a count of anything
  self:assert_equal(0, #users)
  self:assert_equal(0, #id)
  self:assert_equal(0, #query.from(users))
  -- `==` compares values: two attributes of one name are equal, and they are not equal to a literal
  self:assert_true(users.id == query.relation("users").id)
  self:assert_false(users.id == 1)
end

-- Identity and constructors --------------------------------------------------------------------------------------------------------

function T:test_identity_is_accepted_on_integer_types_only()
  for _, accepted in ipairs({ types.small_integer, types.integer, types.big_integer }) do
    self:assert_equal(true, define("id", accepted, { identity = true }).identity)
  end
  for label, refused in pairs({
    boolean = types.boolean, decimal = types.decimal(10, 0), uuid = types.uuid, json = types.json, binary = types.binary,
    date = types.date, varchar = types.varchar(4), text = types.text, time = types.time, timestamp = types.timestamp,
  }) do
    raises(self, EXPRESSION, "identity_misuse", function() return define("id", refused, { identity = true }) end)
    self:assert_equal(false, define("id", refused).identity, label)
  end
end

function T:test_create_relation_has_no_if_not_exists_option()
  -- the last argument is taken as a part of the relation, and a table is neither an attribute definition nor a constraint
  local err = raises(self, EXPRESSION, "invalid_operand", function()
    return query.definition.create_relation("t", define("id", types.integer), { if_not_exists = true })
  end)
  self:assert_true(err.message:find("item 2", 1, true) ~= nil, err.message)
end

function T:test_the_method_form_of_a_connective_refuses_a_nil_in_the_middle()
  local a, b, c = users.id:equals(1), users.id:equals(2), users.id:equals(3)
  raises(self, EXPRESSION, "missing_operand", function() return a:conjunction(b, nil, c) end)
  raises(self, EXPRESSION, "missing_operand", function() return a:disjunction(b, nil, c) end)
  raises(self, EXPRESSION, "missing_operand", function() return a:conjunction(b, c, nil) end)
  self:assert_equal(3, #a:conjunction(b, c).operands)
end

function T:test_between_refuses_a_null_high_bound_as_well_as_a_low_one()
  raises(self, EXPRESSION, "null_operand", function() return users.id:between(1, query.null) end)
  raises(self, EXPRESSION, "null_operand", function() return users.id:between(query.null, 1) end)
  raises(self, EXPRESSION, "missing_operand", function() return users.id:between(1, nil) end)
end

-- Evaluators: the messages follow the prefix rule --------------------------------------------------------------------------------------------

function T:test_the_root_of_a_compile_that_is_not_a_node_is_refused_with_the_operation_that_names_it()
  for _, root in ipairs({ "text", 5, {} }) do
    local err = raises(self, EXPRESSION, "invalid_operand", function() return interface.prepare(root) end)
    self:assert_equal("query.Evaluator.compile", err.context.operation)
    self:assert_true(err.message:find("query.Evaluator.compile: the root must be a node of an expression tree, got " .. type(root), 1, true) == 1,
      err.message)
  end
  local err = self:assert_error(function() return interface.prepare(nil) end)
  self:assert_true(err.message:find("got nil", 1, true) ~= nil, err.message)
end

function T:test_a_default_marker_is_named_by_its_node_kind_in_the_message_of_returning()
  local err = raises(self, EXPRESSION, "invalid_operand", function() return query.insert(users, { "email" }):returning(query.default) end)
  self:assert_true(err.message:find("got a default node", 1, true) ~= nil, err.message)
  err = raises(self, EXPRESSION, "not_a_relation", function() return query.delete(query.from(users)) end)
  self:assert_equal(nil, err.message:find("restrict it with where", 1, true))
  self:assert_true(err.message:find("the target must be a relation made by query.relation(...)", 1, true) ~= nil, err.message)
end

-- Found at the Phase 4 gate ---------------------------------------------------------------------------------------------

function T:test_a_plan_binds_more_parameters_than_a_list_of_the_tree_holds()
  -- a tree that every builder accepts must compile: a batch insert binds tuples times attributes
  local values = {}
  for index = 1, 25000 do values[index] = index end
  local plan = query.Plan({ parameters = values, evaluator = "x" })
  self:assert_equal(25000, #plan.parameters)
  self:assert_equal(25000, plan.parameters[25000])
end

function T:test_the_parameters_of_a_plan_are_bounded_by_the_largest_tree()
  local values = {}
  for index = 1, 1000001 do values[index] = index end
  raises(self, EXPRESSION, "too_many_items", function() return query.Plan({ parameters = values, evaluator = "x" }) end)
end

function T:test_null_is_never_the_receiver_of_an_operator()
  local operators = {
    function() return query.null:equals(1) end,
    function() return query.null:not_equals(1) end,
    function() return query.null:less_than(1) end,
    function() return query.null:between(1, 2) end,
    function() return query.null:in_list({ 1 }) end,
    function() return query.null:in_query(query.from(users):projection(users.id)) end,
    function() return query.null:like("a%") end,
    function() return query.null:plus(1) end,
  }
  for _, operator in ipairs(operators) do raises(self, EXPRESSION, "null_operand", operator) end
  self:assert_equal("is_null", query.null:is_null().kind)
  self:assert_equal("rename", query.null:rename("nothing").kind)
end

function T:test_an_order_key_is_never_the_receiver_of_an_operator()
  local key = users.id:ascending()
  local operators = {
    function() return key:equals(1) end,
    function() return key:between(1, 2) end,
    function() return key:in_list({ 1 }) end,
    function() return key:like("a%") end,
    function() return key:plus(1) end,
    function() return key:is_null() end,
    function() return key:is_not_null() end,
    function() return key:ascending() end,
    function() return key:descending() end,
    function() return key:rename("k") end,
  }
  for _, operator in ipairs(operators) do raises(self, EXPRESSION, "invalid_operand", operator) end
end

function T:test_a_refused_value_is_named_by_its_type_and_never_quoted()
  -- the values of a query often come from a request: a refusal must not carry them into a log (CWE-532)
  local secret, number = "s3cret-token", -4111111111
  local function check(label, reason, value, fn)
    local err = raises(self, EXPRESSION, reason, function() return fn(value) end)
    local text = err.message .. " " .. tostring(err.context.value)
    self:assert_equal(nil, text:find("s3cret", 1, true), label .. ": " .. text)
    self:assert_equal(nil, text:find("4111111111", 1, true), label .. ": " .. text)
    local expected = type(value) == "string" and "got a string" or "got a number"
    self:assert_true(err.message:find(expected, 1, true) ~= nil, label .. ": " .. err.message)
  end
  local base = query.from(users)
  for _, value in ipairs({ secret, number }) do
    check("limit", "invalid_count", value, function(v) return base:limit(v) end)
    check("offset", "invalid_count", value, function(v) return base:offset(v) end)
    check("nulls", "invalid_nulls_order", value, function(v) return users.id:ascending(v) end)
    check("precision", "invalid_data_type", value, function(v) return types.decimal(v) end)
    check("scale", "invalid_data_type", value, function(v) return types.decimal(10, v) end)
    check("length", "invalid_data_type", value, function(v) return types.varchar(v) end)
    check("on_delete", "invalid_action", value, function(v)
      return query.definition.foreign_key({ "a" }, "t", { "b" }, { on_delete = v })
    end)
  end
  local function silent(reason, fn)
    local err = raises(self, EXPRESSION, reason, fn)
    local text = err.message .. " " .. tostring(err.context.value)
    self:assert_equal(nil, text:find("s3cret", 1, true), text)
  end
  silent("invalid_operand", function() return users.email:like("a%", secret) end)
  silent("invalid_text", function() return query.raw(secret .. "\0") end)
  silent("invalid_text", function() return query.raw(secret .. "\255") end)
  silent("invalid_text", function() return query.definition.raw_definition(secret .. "\0") end)
  local err = raises(self, NAME, "invalid_name", function() return query.relation(number) end)
  self:assert_equal("a number", err.context.value)
end

return T
