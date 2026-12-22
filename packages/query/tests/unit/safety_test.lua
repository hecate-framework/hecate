---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields, undefined-field, assign-type-mismatch, inject-field, missing-parameter  -- the tests pass invalid arguments on purpose
-- What keeps hostile input out of a tree and out of its text: names, bound values, safe `tostring`, limits, constants of a
-- definition, forged nodes, unknown options, copies of the arrays a caller gives.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local node_module = require("hecate.query.node")
local T = test.Case("SafetyTest")

local EXPRESSION, NAME = query.InvalidExpressionError, query.InvalidNameError
local types = query.definition.types

local function raises(case, class, reason, fn)
  local err = case:assert_error(fn)
  case:assert_true(core.is_instance_of(err, class), tostring(err))
  case:assert_equal(reason, err.context.reason)
  return err
end

local users = query.relation("users", { attribute_names = { "id", "email", "active" } })
local HOSTILE = "x'; DROP TABLE users; --"

-- A hole in an array is refused, never read as the end of the array --------------------------------------------------

function T:test_in_list_refuses_a_hole_instead_of_dropping_what_follows_it()
  local err = raises(self, EXPRESSION, "missing_operand", function() return users.id:in_list({ 1, nil, 3 }) end)
  self:assert_true(err.message:find("holes", 1, true) ~= nil, err.message)
  raises(self, EXPRESSION, "missing_operand", function() return users.id:in_list({ [1] = 1, [3] = 3 }) end)
  raises(self, EXPRESSION, "missing_operand", function() return users.id:in_list({ 1, 2, x = 3 }) end)
  self:assert_equal(2, #users.id:in_list({ 1, 2 }).items)
end

-- Every entry point that reads a caller-supplied array: `holed` has a hole at position 2 of 3, `valid` is the same call
-- without it. A table is checked by `sequence_length`, a vararg by `argument_count`.
local function entry_points()
  local orders = users.id:ascending()
  local base = query.from(users):projection(users.id)
  return {
    { "in_list", function(a, b, c) return users.id:in_list({ a, b, c }) end, { 1, 2, 3 } },
    { "raw parameters", function(a, b, c) return query.raw("? ? ?", { a, b, c }) end, { 1, 2, 3 } },
    { "primary_key", function(a, b, c) return query.definition.primary_key({ a, b, c }) end, { "a", "b", "c" } },
    { "unique", function(a, b, c) return query.definition.unique({ a, b, c }) end, { "a", "b", "c" } },
    { "foreign_key names", function(a, b, c) return query.definition.foreign_key({ a, b, c }, "t", { "x", "y", "z" }) end, { "a", "b", "c" } },
    { "foreign_key referenced", function(a, b, c) return query.definition.foreign_key({ "x", "y", "z" }, "t", { a, b, c }) end, { "a", "b", "c" } },
    { "create_index keys", function(a, b, c) return query.definition.create_index("i", "users", { a, b, c }) end, { "a", "b", "c" } },
    { "relation attribute_names", function(a, b, c) return query.relation("r", { attribute_names = { a, b, c } }) end, { "a", "b", "c" } },
    { "common_table attribute_names", function(a, b, c)
      return query.common_table("c", base, { attribute_names = { a, b, c } })
    end, { "a", "b", "c" } },
    { "with definitions", function(a, b, c) return query.with({ a, b, c }, base) end,
      { query.common_table("a", base), query.common_table("b", base), query.common_table("c", base) } },
    { "insert attribute_names", function(a, b, c) return query.insert(users, { a, b, c }) end, { "id", "email", "active" } },
    { "insert tuple", function(a, b, c) return query.insert(users, { "id", "email", "active" }):values({ a, b, c }) end, { 1, 2, 3 } },
    { "conjunction", function(a, b, c) return query.conjunction(a, b, c) end,
      { users.id:equals(1), users.id:equals(2), users.id:equals(3) } },
    { "disjunction", function(a, b, c) return query.disjunction(a, b, c) end,
      { users.id:equals(1), users.id:equals(2), users.id:equals(3) } },
    { "projection", function(a, b, c) return query.from(users):projection(a, b, c) end, { users.id, users.email, users.active } },
    { "ordering", function(a, b, c) return query.from(users):ordering(a, b, c) end, { orders, orders, orders } },
    { "grouping", function(a, b, c) return query.from(users):grouping(a, b, c) end, { users.id, users.email, users.active } },
    { "returning", function(a, b, c) return query.delete(users):unrestricted():returning(a, b, c) end,
      { users.id, users.email, users.active } },
    { "insert values", function(a, b, c) return query.insert(users, { "id" }):values(a, b, c) end,
      { { 1 }, { 2 }, { 3 } } },
    { "alter_relation", function(a, b, c) return query.definition.alter_relation("users", a, b, c) end,
      { query.definition.drop_attribute("a"), query.definition.drop_attribute("b"), query.definition.drop_attribute("c") } },
    { "create_relation", function(a, b, c) return query.definition.create_relation("t", a, b, c) end,
      { query.definition.attribute_definition("a", types.integer), query.definition.attribute_definition("b", types.integer),
        query.definition.attribute_definition("c", types.integer) } },
  }
end

local VARARGS = {
  conjunction = true, disjunction = true, projection = true, ordering = true, grouping = true, returning = true,
  ["insert values"] = true, alter_relation = true, create_relation = true,
}

function T:test_an_array_with_a_hole_is_refused_where_every_builder_reads_it()
  for _, entry in ipairs(entry_points()) do
    local label, build, valid = entry[1], entry[2], entry[3]
    -- a hole at position 2 of 3: the value after it must not be dropped
    local err = raises(self, EXPRESSION, "missing_operand", function() return build(valid[1], nil, valid[3]) end)
    self:assert_true(err.message:find("NULL is query.null", 1, true) ~= nil, label .. ": " .. err.message)
    local ok, trailing = pcall(build, valid[1], valid[2], nil)
    if VARARGS[label] then
      -- a vararg writes its nil: it is refused, even at the end
      self:assert_false(ok, label)
      self:assert_equal("missing_operand", trailing.context.reason, label)
    elseif not ok then
      -- an array cannot tell a trailing nil from its end: it is read as two items, never as a hole
      self:assert_true(trailing.context == nil or trailing.context.reason ~= "missing_operand", label .. ": " .. tostring(trailing))
    end
  end
end

function T:test_an_array_without_a_hole_is_read_whole()
  for _, entry in ipairs(entry_points()) do
    local label, build, valid = entry[1], entry[2], entry[3]
    local ok, err = pcall(build, valid[1], valid[2], valid[3])
    -- the call may fail for another reason (the names are only shaped for the hole test), never for a hole
    if not ok then
      self:assert_true(err.context == nil or err.context.reason ~= "missing_operand", label .. ": " .. tostring(err))
    end
  end
  self:assert_equal(3, #users.id:in_list({ 1, 2, 3 }).items)
  self:assert_equal(3, #query.definition.primary_key({ "a", "b", "c" }).attribute_names)
end

function T:test_a_trailing_nil_of_an_array_is_the_end_of_the_array_not_a_hole()
  -- Lua cannot tell { "a", "b", nil } from { "a", "b" }: it is accepted, with two items
  self:assert_equal(2, #users.id:in_list({ 1, 2, nil }).items)
  self:assert_equal(2, #query.definition.primary_key({ "a", "b", nil }).attribute_names)
  self:assert_equal(2, #query.definition.create_index("i", "users", { "a", "b", nil }).keys)
end

function T:test_an_array_refuses_a_key_that_is_not_a_position()
  raises(self, EXPRESSION, "missing_operand", function() return query.definition.primary_key({ "a", [1.5] = "b" }) end)
  raises(self, EXPRESSION, "missing_operand", function() return query.definition.primary_key({ "a", [0] = "b" }) end)
  raises(self, EXPRESSION, "missing_operand", function() return query.definition.primary_key({ "a", [-1] = "b" }) end)
  raises(self, EXPRESSION, "missing_operand", function() return query.definition.create_index("i", "users", { "a", [3] = "c" }) end)
end

-- Unknown options ----------------------------------------------------------------------------------------------------

function T:test_relation_and_common_table_refuse_an_unknown_option()
  local err = raises(self, EXPRESSION, "unknown_option", function() query.relation("t", { databse_schema = "x" }) end)
  self:assert_equal('"databse_schema"', err.context.option)
  err = raises(self, EXPRESSION, "unknown_option", function() query.common_table("c", query.from(users):distinct(), { recursiv = true }) end)
  self:assert_equal('"recursiv"', err.context.option)
  raises(self, EXPRESSION, "invalid_operand", function() query.relation("t", "options") end)
  raises(self, EXPRESSION, "unknown_option", function() query.relation("t", { "a", "b" }) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.common_table("c", query.from(users):distinct(), 5) end)
  raises(self, EXPRESSION, "invalid_operand", function() query.common_table("c", query.from(users):distinct(), { recursive = "yes" }) end)
  self:assert_equal("s", query.from(query.relation("t", { database_schema = "s" })).database_schema)
end

-- Names --------------------------------------------------------------------------------------------------------------

function T:test_the_attributes_cached_by_an_open_namespace_are_bounded()
  local open = query.relation("t")
  for index = 1, 10000 do local _ = open["a" .. index] end
  self:assert_equal("a1", open.a1.name)
  local err = raises(self, EXPRESSION, "too_many_items", function() return open.one_more end)
  self:assert_equal(10000, err.context.limit)
  -- the ones already read stay readable
  self:assert_equal("a10000", open.a10000.name)
end

function T:test_an_unknown_attribute_of_a_closed_namespace_lists_few_names_and_never_echoes_a_long_one()
  local names = {}
  for index = 1, 50 do names[index] = "n" .. index end
  local closed = query.relation("wide", { attribute_names = names })
  local err = raises(self, NAME, "unknown_attribute", function() return closed.missing end)
  self:assert_true(err.message:find("n1, n2", 1, true) ~= nil, err.message)
  self:assert_equal(nil, err.message:find("n50", 1, true))
  self:assert_true(err.message:find("...", 1, true) ~= nil, err.message)
  local long = raises(self, NAME, "unknown_attribute", function() return closed[string.rep("Z", 100)] end)
  self:assert_equal(nil, tostring(long):find(string.rep("Z", 40), 1, true))
end

function T:test_a_namespace_does_not_keep_its_node_reachable_nor_alive()
  local weak = setmetatable({}, { __mode = "v" })
  weak[1] = query.relation("temporary")
  collectgarbage()
  collectgarbage()
  self:assert_equal(nil, weak[1])
  -- the node behind a namespace is found only through the package
  local users_tree = query.from(users)
  self:assert_equal(users_tree, node_module.namespace_node(users))
  self:assert_equal(nil, node_module.namespace_node(users_tree))
  self:assert_equal(nil, node_module.namespace_node("users"))
  self:assert_equal(nil, node_module.namespace_node({}))
end

local HOSTILE_NAMES = {
  empty = "", nul = "a\0b", newline = "a\nb", carriage_return = "a\rb", escape = "a\27b", delete = "a\127b",
  invalid_utf8 = "\xff\xfe", surrogate = "\xed\xa0\x80", overlong = string.rep("x", 129), number = 42, table = {},
}

local ENTRY_POINTS = {
  relation = function(n) query.relation(n) end,
  relation_attribute_names = function(n) query.relation("t", { attribute_names = { n } }) end,
  relation_database_schema = function(n) query.relation("t", { database_schema = n }) end,
  relation_alias = function(n) query.relation("t", { alias = n }) end,
  derived_table_alias = function(n) query.relation(query.from(users):distinct(), { alias = n }) end,
  namespace_attribute = function(n) return query.relation("t")[n] end,
  closed_namespace_attribute = function(n) return users[n] end,
  derived_table_attribute = function(n) return query.relation(query.from(users):distinct(), { alias = "d" })[n] end,
  expression_rename = function(n) users.id:rename(n) end,
  common_table = function(n) query.common_table(n, query.from(users):distinct()) end,
  common_table_attribute_names = function(n) query.common_table("c", query.from(users):projection(users.id), { attribute_names = { n } }) end,
  insert_attribute_names = function(n) query.insert(users, { n }) end,
  update_attribute_names = function(n) query.update(users, { [n] = 1 }) end,
  attribute_definition = function(n) query.definition.attribute_definition(n, types.integer) end,
  primary_key = function(n) query.definition.primary_key({ n }) end,
  unique = function(n) query.definition.unique({ n }) end,
  constraint_name = function(n) query.definition.unique({ "a" }, { name = n }) end,
  foreign_key_attribute_names = function(n) query.definition.foreign_key({ n }, "t", { "id" }) end,
  foreign_key_referenced_attribute_names = function(n) query.definition.foreign_key({ "a" }, "t", { n }) end,
  foreign_key_referenced = function(n) query.definition.foreign_key({ "a" }, n, { "id" }) end,
  create_relation = function(n) query.definition.create_relation(n, query.definition.attribute_definition("a", types.integer)) end,
  drop_relation = function(n) query.definition.drop_relation(n) end,
  rename_relation_name = function(n) query.definition.rename_relation(n, "other") end,
  rename_relation_new_name = function(n) query.definition.rename_relation("t", n) end,
  drop_attribute = function(n) query.definition.drop_attribute(n) end,
  rename_attribute_name = function(n) query.definition.rename_attribute(n, "other") end,
  rename_attribute_new_name = function(n) query.definition.rename_attribute("a", n) end,
  alter_attribute = function(n) query.definition.alter_attribute(n, { not_null = true }) end,
  alter_relation = function(n) query.definition.alter_relation(n, query.definition.drop_attribute("a")) end,
  create_index_name = function(n) query.definition.create_index(n, "t", { "a" }) end,
  create_index_relation = function(n) query.definition.create_index("i", n, { "a" }) end,
  create_index_key = function(n) query.definition.create_index("i", "t", { n }) end,
  drop_index_name = function(n) query.definition.drop_index(n, "t") end,
  drop_index_relation = function(n) query.definition.drop_index("i", n) end,
}

local TARGETS = {
  foreign_key_referenced = true, create_relation = true, drop_relation = true, rename_relation_name = true,
  alter_relation = true, create_index_relation = true, drop_index_relation = true,
}

function T:test_every_name_entry_point_refuses_a_hostile_name()
  local checked = 0
  for entry, build in pairs(ENTRY_POINTS) do
    for label, hostile in pairs(HOSTILE_NAMES) do
      local reads_namespace = entry == "namespace_attribute" or entry == "closed_namespace_attribute" or entry == "derived_table_attribute"
      if reads_namespace and type(hostile) ~= "string" then
        -- an attribute name is always a string: a key of another type is no attribute, it reads nil
        self:assert_equal(nil, build(hostile), entry .. " / " .. label)
        checked = checked + 1
        goto continue
      end
      local err = self:assert_error(function() build(hostile) end)
      if (entry == "create_index_key" or entry == "update_attribute_names") and type(hostile) ~= "string" then
        -- a key is a name or an ordered attribute: anything else is not a key
        self:assert_true(core.is_instance_of(err, EXPRESSION), entry .. " / " .. label .. ": " .. tostring(err))
        self:assert_equal("invalid_operand", err.context.reason, entry .. " / " .. label)
      elseif TARGETS[entry] and type(hostile) ~= "string" then
        -- a relation is given as a name or as a node: anything else is not a relation
        self:assert_true(core.is_instance_of(err, EXPRESSION), entry .. " / " .. label .. ": " .. tostring(err))
        self:assert_equal("not_a_relation", err.context.reason, entry .. " / " .. label)
      else
        self:assert_true(core.is_instance_of(err, NAME), entry .. " / " .. label .. ": " .. tostring(err))
        self:assert_equal("invalid_name", err.context.reason, entry .. " / " .. label)
      end
      checked = checked + 1
      ::continue::
    end
  end
  self:assert_true(checked > 300)
end

function T:test_every_name_entry_point_accepts_a_name_of_128_bytes_and_a_name_with_unusual_printable_characters()
  for _, valid in ipairs({ string.rep("x", 128), "naïve π", 'with "quote" and \'apostrophe\'', "with space; DROP" }) do
    for entry, build in pairs(ENTRY_POINTS) do
      -- an entry point that is refused for another reason than the name (two names the same, ...) is not a name failure
      local ok, err = pcall(build, valid)
      if not ok then self:assert_false(core.is_instance_of(err, NAME) and err.context.reason == "invalid_name", entry) end
    end
  end
end

function T:test_a_refused_name_is_never_echoed_in_full()
  local long = string.rep("Z", 200)
  for entry, build in pairs(ENTRY_POINTS) do
    local err = self:assert_error(function() build(long) end)
    self:assert_equal(nil, tostring(err):find(string.rep("Z", 10), 1, true), entry)
  end
  local err = self:assert_error(function() query.relation(string.rep("a", 40) .. "\0" .. string.rep("b", 400)) end)
  self:assert_equal(nil, tostring(err):find(string.rep("b", 60), 1, true))
  self:assert_equal(nil, tostring(err):find("\0", 1, true))
end

-- Raw, like ----------------------------------------------------------------------------------------------------------

function T:test_raw_refuses_a_nul_and_like_takes_one_printable_ascii_escape()
  raises(self, EXPRESSION, "invalid_text", function() query.raw("a\0b") end)
  raises(self, EXPRESSION, "invalid_text", function() query.raw("a = ?\0", { 1 }) end)
  for _, escape in ipairs({ "\n", "\0", "\127", "é", "ab", "" }) do
    raises(self, EXPRESSION, "invalid_operand", function() users.email:like("a%", escape) end)
  end
  raises(self, EXPRESSION, "invalid_operand", function() users.email:like("a%", 5) end)
  for _, escape in ipairs({ "!", "\\", "'", " ", "~" }) do
    self:assert_equal(escape, users.email:like("a%", escape).escape)
  end
end

-- Bound values -------------------------------------------------------------------------------------------------------

local function parameter_values(root)
  local values = {}
  node_module.walk(root, function(visited) if visited.kind == "parameter" then values[#values + 1] = visited.value end end)
  return values
end

function T:test_a_hostile_string_is_always_a_bound_parameter_never_text()
  local builds = {
    like = users.email:like(HOSTILE),
    between = users.email:between(HOSTILE, HOSTILE .. "2"),
    in_list = users.email:in_list({ HOSTILE, "b" }),
    equals = users.email:equals(HOSTILE),
    raw = query.raw("a = ?", { HOSTILE }),
    insert = query.insert(users, { "email" }):values({ HOSTILE }),
    update = query.update(users, { email = HOSTILE }):where(users.id:equals(1)),
  }
  local expected = { like = 1, between = 2, in_list = 2, equals = 1, raw = 1, insert = 1, update = 1 }
  for label, built in pairs(builds) do
    local values = parameter_values(built)
    self:assert_equal(expected[label] + (label == "update" and 1 or 0), #values, label)
    self:assert_equal(HOSTILE, values[1], label)
    self:assert_equal(nil, built:describe():find("DROP", 1, true), label)
    self:assert_equal(nil, tostring(built):find("DROP", 1, true), label)
    self:assert_true(built:describe({ values = true }):find("DROP", 1, true) ~= nil, label)
  end
end

function T:test_limit_and_offset_take_integers_only_never_text()
  for _, hostile in ipairs({ HOSTILE, "1", 1.5, -1, 1 / 0 }) do
    raises(self, EXPRESSION, "invalid_count", function() query.from(users):limit(hostile) end)
    raises(self, EXPRESSION, "invalid_count", function() query.from(users):offset(hostile) end)
  end
  self:assert_equal(5, query.from(users):limit(5).count)
end

-- Safe text ----------------------------------------------------------------------------------------------------------

function T:test_tostring_never_prints_a_bound_value()
  local comparison = users.email:equals("SECRET")
  self:assert_equal(nil, tostring(comparison):find("SECRET", 1, true))
  self:assert_true(tostring(comparison):find("parameter(<string>)", 1, true) ~= nil)
  self:assert_equal(nil, tostring(query.raw("x=?", { "SECRET" })):find("SECRET", 1, true))
  self:assert_true(tostring(users.id:equals(42)):find("parameter(<number>)", 1, true) ~= nil)
  self:assert_true(tostring(users.id:equals(true)):find("parameter(<boolean>)", 1, true) ~= nil)
  local create = query.definition.create_relation("t", query.definition.attribute_definition("a", types.text, { default = "SECRET" }),
    query.definition.check(query.relation("t").a:not_equals("SECRET")))
  self:assert_equal(nil, tostring(create):find("SECRET", 1, true))
  self:assert_true(tostring(create):find("constant(<string>)", 1, true) ~= nil)
  self:assert_equal(nil, tostring(query.update(users, { email = "SECRET" }):unrestricted()):find("SECRET", 1, true))
  self:assert_equal(nil, tostring(query.insert(users, { "email" }):values({ "SECRET" })):find("SECRET", 1, true))
end

function T:test_describe_with_values_shows_them_for_tests()
  local comparison = users.email:equals("SECRET")
  self:assert_true(comparison:describe({ values = true }):find('parameter(value="SECRET")', 1, true) ~= nil)
  self:assert_equal(tostring(comparison), comparison:describe())
  self:assert_equal(tostring(comparison), comparison:describe({}))
end

function T:test_the_text_of_a_tree_has_no_raw_line_break()
  local text = tostring(query.raw("first\nsecond\r\27[31m \"quoted\" \\"))
  self:assert_equal(nil, text:find("[\0-\31\127]"))
  self:assert_true(text:find("first\\x0Asecond\\x0D\\x1B[31m \\x22quoted\\x22 \\x5C", 1, true) ~= nil, text)
  -- `query.raw` refuses invalid UTF-8; a node built through its class (which validates nothing) still prints on one ASCII line
  local forged = query.nodes.Raw({ text = "\xff\xfe bytes", parameters = query.NodeList({}) })
  self:assert_equal(nil, tostring(forged):find("[\128-\255]"))
  local long = tostring(query.raw(string.rep("a", 5000)))
  self:assert_true(#long < 400 and long:find("5000 bytes", 1, true) ~= nil, long)
end

function T:test_tostring_of_a_deep_tree_does_not_overflow_the_c_stack()
  ---@type hecate.query.QueryExpression
  local q = query.from(users)
  for _ = 1, 250 do q = q:distinct() end
  local text = tostring(q)
  self:assert_equal(250, select(2, text:gsub("distinct%(", "")))
  local p = users.id:equals(1)
  for _ = 1, 250 do p = p:negation() end
  self:assert_true(#tostring(p) > 0)
end

function T:test_the_text_of_a_tree_that_shares_nodes_is_bounded()
  local p = users.id:equals(1)
  for _ = 1, 17 do p = p:conjunction(p) end -- about 400,000 leaves as text, 17 levels in memory (the weight limit stops it there)
  self:assert_true(#tostring(p) < 3 * 1024 * 1024)
end

-- Limits -------------------------------------------------------------------------------------------------------------

function T:test_a_tree_is_at_most_256_nodes_deep()
  ---@type hecate.query.QueryExpression
  local q = query.from(users)
  self:assert_equal(1, q.depth)
  for _ = 1, 255 do q = q:distinct() end
  self:assert_equal(256, q.depth)
  local err = raises(self, EXPRESSION, "too_deep", function() q:distinct() end)
  self:assert_equal(256, err.context.limit)
  local p = users.id:equals(1) -- depth 2
  for _ = 1, 254 do p = p:negation() end
  self:assert_equal(256, p.depth)
  raises(self, EXPRESSION, "too_deep", function() p:negation() end)
  raises(self, EXPRESSION, "too_deep", function() query.from(users):selection(p) end)
end

function T:test_the_depth_of_a_node_is_computed_from_its_children()
  self:assert_equal(1, users.id.depth)
  self:assert_equal(2, users.id:equals(1).depth)
  self:assert_equal(3, users.id:equals(1):negation().depth)
  self:assert_equal(3, query.from(users):selection(users.id:equals(1)).depth)
  local orders = query.relation("o", { attribute_names = { "uid" } })
  self:assert_equal(3, query.from(users):join(orders, orders.uid:equals(users.id)).depth)
  self:assert_equal(4, query.from(users):join(orders, orders.uid:equals(users.id)):distinct().depth)
end

function T:test_a_list_holds_at_most_10000_items()
  local items = {}
  for index = 1, 10000 do items[index] = index end
  self:assert_equal(10000, #users.id:in_list(items).items)
  self:assert_equal(10000, #query.NodeList(items))
  items[10001] = 10001
  local err = raises(self, EXPRESSION, "too_many_items", function() users.id:in_list(items) end)
  self:assert_equal(10000, err.context.limit)
  raises(self, EXPRESSION, "too_many_items", function() query.NodeList(items) end)
  raises(self, EXPRESSION, "too_many_items", function() query.conjunction(table.unpack(items)) end)
  raises(self, EXPRESSION, "too_many_items", function() query.raw("a", items) end)
  raises(self, EXPRESSION, "too_many_items", function() query.from(users):projection(table.unpack(items)) end)
  local names = {}
  for index = 1, 10001 do names[index] = "n" .. index end
  raises(self, EXPRESSION, "too_many_items", function() query.definition.primary_key(names) end)
  raises(self, EXPRESSION, "too_many_items", function() query.relation("t", { attribute_names = names }) end)
  raises(self, EXPRESSION, "too_many_items", function() query.definition.create_index("i", "t", names) end)
  local tuples = {}
  for index = 1, 10001 do tuples[index] = { index } end
  raises(self, EXPRESSION, "too_many_items", function() query.insert(users, { "id" }):values(table.unpack(tuples)) end)
end

function T:test_walk_and_find_kind_are_iterative_and_keep_the_walk_order()
  local predicate = users.id:between(1, 5):conjunction(users.email:in_list({ "a", "b" }), query.raw("x"))
  local kinds = {}
  node_module.walk(predicate, function(visited) kinds[#kinds + 1] = visited.kind end)
  self:assert_equal("conjunction,between,attribute,parameter,parameter,in_list,attribute,parameter,parameter,raw",
    table.concat(kinds, ","))
  self:assert_equal("parameter", node_module.find_kind(predicate, "parameter").kind)
  self:assert_equal(1, node_module.find_kind(predicate, "parameter").value)
  self:assert_equal("raw", node_module.find_kind(predicate, "raw").kind)
  self:assert_equal(nil, node_module.find_kind(predicate, "aggregate"))
  -- a sub-query belongs to its own query: the walk does not enter it
  local inside = query.from(users):selection(users.id:equals(1)):exists()
  self:assert_equal(nil, node_module.find_kind(inside, "comparison"))
  -- the deepest trees the limit allows
  local deep = users.id:equals(1)
  for _ = 1, 250 do deep = deep:negation() end
  local count = 0
  node_module.walk(deep, function() count = count + 1 end)
  self:assert_equal(253, count)
  self:assert_equal("attribute", node_module.find_kind(deep, "attribute").kind)
end

-- Forged nodes and exported classes ----------------------------------------------------------------------------------

function T:test_a_node_cannot_be_given_a_kind_or_the_fields_of_the_class()
  for _, key in ipairs({ "kind", "field_names", "depth", "is_query", "is_statement", "is_definition", "is_constraint",
    "is_alteration", "is_data_type" }) do
    raises(self, EXPRESSION, "reserved_field", function() query.Node({ [key] = true }) end)
    raises(self, EXPRESSION, "reserved_field", function() query.nodes.Parameter({ value = 1, [key] = "x" }) end)
    raises(self, EXPRESSION, "reserved_field", function() query.Expression({ [key] = "x" }) end)
  end
  raises(self, EXPRESSION, "reserved_field", function() query.nodes.Selection({ input = users, kind = "join" }) end)
  raises(self, EXPRESSION, "reserved_field", function() query.nodes.Relation({ name = "t", kind = "x", attribute_names = query.NodeList({}) }) end)
  self:assert_equal("parameter", query.nodes.Parameter({ value = 1 }).kind)
end

function T:test_every_node_class_is_exported_read_only_and_recognises_its_nodes()
  self:assert_true(core.is_instance_of(query.from(users):selection(true), query.nodes.Selection))
  self:assert_false(core.is_instance_of(query.from(users):selection(true), query.nodes.Projection))
  self:assert_true(core.is_instance_of(query.from(users), query.nodes.Relation))
  self:assert_true(core.is_instance_of(query.insert(users, { "id" }), query.nodes.Insert))
  self:assert_true(core.is_instance_of(query.definition.drop_relation("t"), query.nodes.DropRelation))
  self:assert_true(core.is_instance_of(query.null, query.nodes.Null))
  self:assert_true(core.is_instance_of(query.default, query.nodes.Default))
  self:assert_true(core.is_instance_of(types.integer, query.nodes.IntegerType))
  local count = 0
  for name, class in pairs(query.nodes) do
    self:assert_equal("string", type(class.kind), name)
    self:assert_equal("table", type(class.field_names), name)
    count = count + 1
  end
  self:assert_true(count > 60)
  self:assert_true(core.is_instance_of(self:assert_error(function() query.nodes.Selection = false end), core.ConformanceError))
end

-- Constants of a definition ------------------------------------------------------------------------------------------

local define = query.definition.attribute_definition

function T:test_a_literal_of_a_definition_is_a_constant_never_a_parameter()
  local text = define("note", types.text, { default = "x" })
  self:assert_equal("constant", text.default.kind)
  self:assert_equal("x", text.default.value)
  self:assert_equal("constant", define("n", types.integer, { default = 5 }).default.kind)
  self:assert_equal("constant", define("b", types.boolean, { default = false }).default.kind)
  self:assert_equal("constant", define("p", types.text, { default = query.parameter("x") }).default.kind)
  self:assert_equal("constant", query.definition.alter_attribute("a", { default = "x" }).default.kind)
  local check = query.definition.check(query.relation("t").a:between(1, 9):conjunction(query.relation("t").b:like("a%", "!")))
  local kinds = {}
  node_module.walk(check, function(visited) kinds[#kinds + 1] = visited.kind end)
  self:assert_equal(nil, node_module.find_kind(check, "parameter"))
  self:assert_equal("check,conjunction,between,attribute,constant,constant,like,attribute,constant", table.concat(kinds, ","))
  self:assert_equal(1, node_module.find_kind(check, "constant").value)
  self:assert_equal(true, query.definition.check(true).predicate.value)
  self:assert_equal("constant", query.definition.check(true).predicate.kind)
end

function T:test_a_constant_string_is_valid_utf8_without_nul_and_at_most_4096_bytes()
  local ok = string.rep("a", 4096)
  self:assert_equal(ok, define("a", types.text, { default = ok }).default.value)
  self:assert_equal("é", define("a", types.text, { default = "é" }).default.value)
  for _, bad in ipairs({ ok .. "a", "a\0b", "\xff", "\xed\xa0\x80" }) do
    local err = raises(self, EXPRESSION, "invalid_constant", function() define("a", types.text, { default = bad }) end)
    self:assert_equal(nil, tostring(err):find("\xff", 1, true))
    raises(self, EXPRESSION, "invalid_constant", function() query.definition.alter_attribute("a", { default = bad }) end)
    raises(self, EXPRESSION, "invalid_constant", function()
      query.definition.check(query.relation("t").a:equals(bad))
    end)
    raises(self, EXPRESSION, "invalid_constant", function() define("a", types.text, { default = query.parameter(bad) }) end)
  end
end

function T:test_checking_a_definition_never_changes_the_predicate_it_was_given()
  local predicate = query.relation("t").a:equals("x")
  local before = predicate:describe({ values = true })
  local check = query.definition.check(predicate)
  self:assert_equal(before, predicate:describe({ values = true }))
  self:assert_equal("parameter", predicate.right.kind)
  self:assert_equal("constant", check.predicate.right.kind)
end

function T:test_a_raw_default_or_check_is_written_as_it_is_and_has_no_placeholder()
  self:assert_equal("raw", define("at", types.timestamp, { default = query.raw("CURRENT_TIMESTAMP") }).default.kind)
  raises(self, EXPRESSION, "placeholder_in_definition", function() define("at", types.text, { default = query.raw("?", { 1 }) }) end)
  -- `??` stays in the text: the translator collapses it to `?`
  self:assert_equal("data ?? 'k'", define("d", types.text, { default = query.raw("data ?? 'k'") }).default.text)
end

-- Copies and determinism ---------------------------------------------------------------------------------------------

function T:test_update_assignments_given_in_any_order_give_the_same_tree()
  local names = {}
  for index = 1, 30 do names[index] = ("attribute_%02d"):format(index) end
  local wide = query.relation("wide", { attribute_names = names })
  local forward, backward = {}, {}
  for index = 1, 30 do forward[names[index]] = index end
  for index = 30, 1, -1 do backward[names[index]] = index end
  local first = query.update(wide, forward):unrestricted()
  local second = query.update(wide, backward):unrestricted()
  self:assert_equal(first:describe({ values = true }), second:describe({ values = true }))
  self:assert_equal("attribute_01", first.assignments[1].name)
  self:assert_equal("attribute_30", first.assignments[30].name)
end

function T:test_the_arrays_a_caller_gives_are_copied_not_adopted()
  local items = { 1, 2 }
  local list = users.id:in_list(items)
  items[1], items[3] = 99, 3
  self:assert_equal(2, #list.items)
  self:assert_equal(1, list.items[1].value)

  local names = { "a", "b" }
  local key = query.definition.primary_key(names)
  names[1], names[3] = "z", "c"
  self:assert_equal(2, #key.attribute_names)
  self:assert_equal("a", key.attribute_names[1])

  local referenced = { "id" }
  local foreign = query.definition.foreign_key({ "a" }, "t", referenced)
  referenced[1] = "z"
  self:assert_equal("id", foreign.referenced_attribute_names[1])

  local parameters = { "A" }
  local raw = query.raw("a = ?", parameters)
  parameters[1] = "B"
  self:assert_equal("A", raw.parameters[1].value)

  local declared = { "id", "email" }
  local relation = query.relation("t", { attribute_names = declared })
  declared[1] = "z"
  self:assert_equal("id", query.from(relation).attribute_names[1])

  local row = { "a@x" }
  local insert = query.insert(users, { "email" }):values(row)
  row[1] = "b@x"
  self:assert_equal("a@x", insert.tuples[1].items[1].value)

  local columns = { "id" }
  local insert_names = query.insert(users, columns)
  columns[1] = "email"
  self:assert_equal("id", insert_names.attribute_names[1])

  local keys = { "a" }
  local index = query.definition.create_index("i", "t", keys)
  keys[1] = "b"
  self:assert_equal("a", index.keys[1].name)
end

return core.finalise(T)
