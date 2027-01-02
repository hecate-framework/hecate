-- `compile` and `supports` of the SQL evaluators agree with what `translate` writes of the database-schema definitions,
-- whose parts (attribute definitions, data types, constraints, alterations) are written by their parent and not visited.
local test = require("hecate.test")
local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local nodes = require("hecate.query.node")
local T = test.Case("SqlEvaluatorDefinitionTest")

local d = query.definition
local types = d.types
local DIALECTS = { "postgresql", "mysql", "mariadb", "sqlite", "sqlserver" }

local function column(name, attribute_type, options) return d.attribute_definition(name or "id", attribute_type or types.integer, options) end
local function created(...) return d.create_relation("t", column(), ...) end
local function altered(alteration) return d.alter_relation("t", alteration) end

local TYPES = {
  small_integer = types.small_integer, integer = types.integer, big_integer = types.big_integer, text = types.text,
  boolean = types.boolean, binary = types.binary, date = types.date, time = types.time, timestamp = types.timestamp,
  timestamp_with_time_zone = types.timestamp_with_time_zone, uuid = types.uuid, json = types.json,
  decimal = types.decimal(10, 2), varchar = types.varchar(20), array = types.array(types.integer),
}

local ARRAY = { mysql = "array_type", mariadb = "array_type", sqlite = "array_type", sqlserver = "array_type" }

-- Every tree, and the node kind that each dialect refuses of it (`UnsupportedNodeError`, with `context.feature` when the
-- dialect writes the kind in part). A dialect left out writes the tree.
local TREES = {
  create_relation = { created() },
  attribute_options = { d.create_relation("t", column("id", types.integer, { identity = true, not_null = true }),
    column("label", types.text, { default = "x" }), column("at", types.date, { default = query.null }),
    d.primary_key({ "id" })) },
  primary_key = { created(d.primary_key({ "id" }, { name = "pk" })) },
  unique = { created(d.unique({ "id" })) },
  foreign_key = { created(d.foreign_key({ "id" }, "other", { "id" }, { on_delete = "cascade" })) },
  check = { created(d.check(query.relation("t", { attribute_names = { "id" } }).id:greater_than(0))) },
  drop_relation = { d.drop_relation("t") },
  rename_relation = { d.rename_relation("t", "u") },
  create_index = { d.create_index("i", "t", { "id" }, { unique = true }) },
  drop_index = { d.drop_index("i", "t") },
  raw_definition = { d.raw_definition("SELECT 1") },
  add_attribute = { altered(d.add_attribute(column("more"))) },
  drop_attribute = { altered(d.drop_attribute("id")) },
  rename_attribute = { altered(d.rename_attribute("id", "key")) },
  alter_default = { altered(d.alter_attribute("id", { default = 1 })), sqlite = "alter_attribute", sqlserver = "alter_attribute" },
  alter_type = { altered(d.alter_attribute("id", { type = types.big_integer })),
    mysql = "alter_attribute", mariadb = "alter_attribute", sqlite = "alter_attribute", sqlserver = "alter_attribute" },
  add_constraint = { altered(d.add_constraint(d.unique({ "id" }))), sqlite = "add_constraint" },
  drop_constraint = { altered(d.drop_constraint("c")), sqlite = "drop_constraint" },
}
for name, data_type in pairs(TYPES) do
  local refused = name == "array" and ARRAY or {}
  TREES["type_" .. name] = { d.create_relation("t", column("a", data_type)) }
  for dialect, kind in pairs(refused) do TREES["type_" .. name][dialect] = kind end
end
-- a data type is also written by the alterations
TREES.add_array = { altered(d.add_attribute(column("a", types.array(types.text)))), mysql = "array_type",
  mariadb = "array_type", sqlite = "array_type", sqlserver = "array_type" }

local function walk(root, visit)
  visit(root)
  for _, child in ipairs(root:children()) do walk(child, visit) end
end

for _, dialect in ipairs(DIALECTS) do
  T["test_" .. dialect .. "_compiles_exactly_the_definitions_it_translates"] = function(self)
    local descriptor = { dialect = dialect, version = "99.0.0" }
    local evaluator = sql.evaluator(descriptor)
    for name, entry in pairs(TREES) do
      local root, refused, label = entry[1], entry[dialect], dialect .. " " .. name
      local translated, statements = pcall(sql.dialect.translate, descriptor, root)
      local compiled, result = pcall(evaluator.compile, evaluator, root)
      self:assert_equal(refused == nil, translated, label .. " translate")
      self:assert_equal(translated, compiled, label .. " compile")
      if compiled then
        self:assert_equal(#statements, #result.statements, label)
        walk(root, function(current) self:assert_true(evaluator:supports(current.kind), label .. " " .. current.kind) end)
      else
        self:assert_true(core.is_instance_of(result, query.UnsupportedNodeError), label)
        self:assert_equal(refused, (result --[[@as hecate.query.UnsupportedNodeError]]).context.kind, label)
        local context = (result --[[@as hecate.query.UnsupportedNodeError]]).context
        self:assert_false(evaluator:supports(refused, context.feature), label)
      end
    end
  end
end

-- A new node kind fails here until a dialect writes it, and a new definition kind until a tree above holds it.
function T:test_every_node_kind_is_written_by_a_dialect()
  local in_trees = {}
  for _, entry in pairs(TREES) do walk(entry[1], function(current) in_trees[current.kind] = true end) end
  for kind, class in pairs(nodes.by_kind) do
    local written = false
    for _, dialect in ipairs(DIALECTS) do
      if sql.evaluator({ dialect = dialect, version = "99.0.0" }):supports(kind) then written = true end
    end
    self:assert_true(written, kind)
    if class.is_definition or class.is_constraint or class.is_alteration or class.is_data_type
      or kind == "attribute_definition" or kind == "index_key" then
      self:assert_true(in_trees[kind] == true, "no tree holds " .. kind)
    end
  end
end

function T:test_the_parts_written_by_data_manipulation_and_with_compile()
  local users = query.relation("users", { attribute_names = { "id" } })
  local named = query.common_table("named", query.from(users))
  local roots = {
    query.update(users, { id = 1 }):unrestricted(),
    query.with({ named }, query.from(query.relation("named", { attribute_names = { "id" } }))),
  }
  for _, dialect in ipairs(DIALECTS) do
    local evaluator = sql.evaluator({ dialect = dialect, version = "99.0.0" })
    for _, root in ipairs(roots) do self:assert_true(#evaluator:compile(root).statements == 1, dialect) end
  end
  self:assert_false(sql.evaluator({ dialect = "sqlite" }):supports("default"))
end

-- The four constraints added, and one dropped by name: `ALTER TABLE ... ADD`/`DROP CONSTRAINT` (ISO/IEC 9075-2, 11.4).
local function constraint_golden(q, prefix, predicate)
  return {
    prefix .. "ADD CONSTRAINT " .. q("pk") .. " PRIMARY KEY (" .. q("id") .. ")",
    prefix .. "ADD CONSTRAINT " .. q("uq") .. " UNIQUE (" .. q("a") .. ", " .. q("b") .. ")",
    prefix .. "ADD CONSTRAINT " .. q("fk") .. " FOREIGN KEY (" .. q("a") .. ") REFERENCES " .. q("other") .. " (" .. q("id")
      .. ") ON DELETE CASCADE ON UPDATE NO ACTION",
    prefix .. "ADD CONSTRAINT " .. q("ck") .. " CHECK (" .. predicate .. ")",
    prefix .. "ADD UNIQUE (" .. q("a") .. ")",
    prefix .. "DROP CONSTRAINT " .. q("uq"),
  }
end

local function double(name) return '"' .. name .. '"' end
local function backtick(name) return "`" .. name .. "`" end
local function bracket(name) return "[" .. name .. "]" end

local QUOTES = { postgresql = double, mysql = backtick, mariadb = backtick, sqlserver = bracket }

local function constraint_changes()
  local t = query.relation("t", { attribute_names = { "id" } })
  return d.alter_relation("t",
    d.add_constraint(d.primary_key({ "id" }, { name = "pk" })),
    d.add_constraint(d.unique({ "a", "b" }, { name = "uq" })),
    d.add_constraint(d.foreign_key({ "a" }, "other", { "id" }, { name = "fk", on_delete = "cascade" })),
    d.add_constraint(d.check(t.id:greater_than(0), { name = "ck" })),
    d.add_constraint(d.unique({ "a" })),
    d.drop_constraint("uq"))
end

for dialect, q in pairs(QUOTES) do
  T["test_" .. dialect .. "_adds_and_drops_constraints"] = function(self)
    local statements = sql.dialect.translate({ dialect = dialect }, constraint_changes())
    local texts = {}
    for index, statement in ipairs(statements) do texts[index] = statement.text end
    local predicate = q("t") .. "." .. q("id") .. " > 0"
    self:assert_equal(constraint_golden(q, "ALTER TABLE " .. q("t") .. " ", predicate), texts)
  end
end

function T:test_sqlite_says_why_it_cannot_change_a_constraint()
  for _, alteration in ipairs({ d.add_constraint(d.unique({ "id" })), d.drop_constraint("c") }) do
    local err = self:assert_error(function() sql.dialect.translate({ dialect = "sqlite" }, altered(alteration)) end)
    self:assert_true(core.is_instance_of(err, sql.TranslationError))
    self:assert_equal("unsupported_feature", err.context.reason)
    self:assert_equal(alteration.kind, err.context.feature)
    self:assert_match("create the relation again", err.message)
    local refused = self:assert_error(function() sql.evaluator({ dialect = "sqlite" }):compile(altered(alteration)) end)
    self:assert_match("sqlite", refused.message)
  end
end

return T
