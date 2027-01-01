-- The database-schema definition API (DDL), owned by `query` and not by `migration` or `sql` (OQ-58, OQ-176), grouped under
-- `query.definition` (`query.definition.create_relation`, `query.definition.types`, ...): immutable
-- nodes that describe the relations, the constraints and the indexes of a database schema, without any dialect. A definition
-- is statement-like: it is not a relational expression, so every place that expects a query refuses it (`not_a_query`).
-- Only the structure is built and checked here; the text, the capabilities of a dialect and whether the definitions of a
-- migration run in one transaction (transactional DDL) are the translators' (`hecate.sql`). A definition binds nothing, and
-- `query` knows no limit of a database (the length of a `varchar`, the precision of a `decimal`): the translators enforce them.
--
-- DDL accepts no bound parameter (ISO/IEC 9075-2, section 11.5 `<default clause>` and 11.9 `<check constraint definition>` take
-- literals): a literal of a default or of a check is a `constant` node (never a `parameter`), validated here, which a translator
-- writes inline, escaped, and never binds.
global <const> require, type, ipairs, pairs, select, table, utf8

local core = require("hecate.core")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")
local query_expression = require("hecate.query.query_expression")
local statement = require("hecate.query.statement")
local data_type = require("hecate.query.data_type")

local Node, NodeList, define = node.Node, node.NodeList, node.define
local invalid, invalid_name, check_name = expression.invalid, expression.invalid_name, expression.check_name
local read_options = expression.read_options
local Relation, DataType = query_expression.Relation, data_type.DataType

--- The definition builders, `query.definition`: the relations (`create_relation`, `drop_relation`, `rename_relation`,
--- `alter_relation` and its changes `add_attribute`, `drop_attribute`, `rename_attribute`, `alter_attribute`, `add_constraint`,
--- `drop_constraint`), the indexes (`create_index`, `drop_index`), `raw_definition`, and the parts of a definition
--- (`attribute_definition`, `primary_key`, `unique`, `foreign_key`, `check`, the portable `types`). The first argument of a
--- builder is the object that is created, dropped or altered.
---@class hecate.query.definition
---@field types hecate.query.types  the portable data types: `types.integer`, `types.varchar(n)`, ...
local public = {}

local M = { public = public }

--- A definition: a statement of the database-schema definition API (`create_relation`, `drop_relation`, `rename_relation`,
--- `alter_relation`, `create_index`, `drop_index`, `raw_definition`). It is a `Statement` that is not a query. `is_definition`
--- is `true` on it.
---@class hecate.query.DefinitionStatement : hecate.query.Statement
---@field is_definition boolean
---@overload fun(fields: table): hecate.query.DefinitionStatement
---@diagnostic disable-next-line: param-type-mismatch  -- the base is a class declared with `---@class`, an overloaded callable
local Definition = core.value_class("DefinitionStatement", statement.Statement)
Definition.is_definition = true
core.finalise(Definition)

--- A constraint of a relation (`primary_key`, `unique`, `foreign_key`, `check`): a part of `create_relation`.
---@class hecate.query.Constraint : hecate.query.Node
---@field is_constraint boolean
---@field constraint_name? string  the name given to the constraint; the dialect chooses one when absent
---@overload fun(fields: table): hecate.query.Constraint
---@diagnostic disable-next-line: param-type-mismatch
local Constraint = core.value_class("Constraint", Node)
Constraint.is_constraint = true
core.finalise(Constraint)

--- A change of `alter_relation` (`add_attribute`, `drop_attribute`, `rename_attribute`, `alter_attribute`, `add_constraint`,
--- `drop_constraint`).
---@class hecate.query.Alteration : hecate.query.Node
---@field is_alteration boolean
---@overload fun(fields: table): hecate.query.Alteration
---@diagnostic disable-next-line: param-type-mismatch
local Alteration = core.value_class("Alteration", Node)
Alteration.is_alteration = true
core.finalise(Alteration)

---@class hecate.query.AttributeDefinition : hecate.query.Node
---@field name string
---@field type hecate.query.DataType
---@field not_null boolean  the attribute refuses NULL
---@field default? hecate.query.Node  a `constant`, `null` or a `raw` without placeholder
---@field identity boolean  the database generates the value (identity, auto-increment); an integer attribute only
---@overload fun(fields: table): hecate.query.AttributeDefinition
local AttributeDefinition = define("AttributeDefinition", Node, "attribute_definition",
  { "name", "type", "not_null", "default", "identity" })

---@class hecate.query.PrimaryKey : hecate.query.Constraint
---@field attribute_names hecate.query.NodeList
---@overload fun(fields: table): hecate.query.PrimaryKey
local PrimaryKey = define("PrimaryKey", Constraint, "primary_key", { "constraint_name", "attribute_names" })

---@class hecate.query.Unique : hecate.query.Constraint
---@field attribute_names hecate.query.NodeList
---@overload fun(fields: table): hecate.query.Unique
local Unique = define("Unique", Constraint, "unique", { "constraint_name", "attribute_names" })

---@class hecate.query.ForeignKey : hecate.query.Constraint
---@field attribute_names hecate.query.NodeList  the attributes of the referencing relation
---@field referenced_name string  the referenced relation
---@field referenced_database_schema? string
---@field referenced_attribute_names hecate.query.NodeList  as many as `attribute_names`
---@field on_delete string  `no_action`, `restrict`, `cascade`, `set_null` or `set_default`
---@field on_update string  as `on_delete`
---@overload fun(fields: table): hecate.query.ForeignKey
local ForeignKey = define("ForeignKey", Constraint, "foreign_key", { "constraint_name", "attribute_names",
  "referenced_name", "referenced_database_schema", "referenced_attribute_names", "on_delete", "on_update" })

---@class hecate.query.Check : hecate.query.Constraint
---@field predicate hecate.query.Expression  over the attributes of the relation; no aggregate, no sub-query
---@overload fun(fields: table): hecate.query.Check
local Check = define("Check", Constraint, "check", { "constraint_name", "predicate" })

---@class hecate.query.IndexKey : hecate.query.Node
---@field name string  the attribute
---@field direction string  `ascending` or `descending`
---@overload fun(fields: table): hecate.query.IndexKey
local IndexKey = define("IndexKey", Node, "index_key", { "name", "direction" })

---@class hecate.query.AddAttribute : hecate.query.Alteration
---@field attribute hecate.query.AttributeDefinition
---@overload fun(fields: table): hecate.query.AddAttribute
local AddAttribute = define("AddAttribute", Alteration, "add_attribute", { "attribute" })

---@class hecate.query.DropAttribute : hecate.query.Alteration
---@field name string
---@overload fun(fields: table): hecate.query.DropAttribute
local DropAttribute = define("DropAttribute", Alteration, "drop_attribute", { "name" })

---@class hecate.query.RenameAttribute : hecate.query.Alteration
---@field name string
---@field new_name string
---@overload fun(fields: table): hecate.query.RenameAttribute
local RenameAttribute = define("RenameAttribute", Alteration, "rename_attribute", { "name", "new_name" })

---@class hecate.query.AlterAttribute : hecate.query.Alteration
---@field name string
---@field type? hecate.query.DataType  the new type, absent when unchanged
---@field not_null? boolean  the new nullability (`true`: SET NOT NULL), absent when unchanged
---@field default? hecate.query.Node  the new default, absent when unchanged
---@field drop_default boolean  the default is removed
---@overload fun(fields: table): hecate.query.AlterAttribute
local AlterAttribute = define("AlterAttribute", Alteration, "alter_attribute",
  { "name", "type", "not_null", "default", "drop_default" })

---@class hecate.query.AddConstraint : hecate.query.Alteration
---@field constraint hecate.query.Constraint
---@overload fun(fields: table): hecate.query.AddConstraint
local AddConstraint = define("AddConstraint", Alteration, "add_constraint", { "constraint" })

---@class hecate.query.DropConstraint : hecate.query.Alteration
---@field name string  the constraint
---@overload fun(fields: table): hecate.query.DropConstraint
local DropConstraint = define("DropConstraint", Alteration, "drop_constraint", { "name" })

---@class hecate.query.CreateRelation : hecate.query.DefinitionStatement
---@field name string
---@field database_schema? string
---@field attributes hecate.query.NodeList  non-empty `attribute_definition` nodes, distinct names
---@field constraints hecate.query.NodeList  `primary_key`, `unique`, `foreign_key` and `check` nodes, in the order given
---@overload fun(fields: table): hecate.query.CreateRelation
local CreateRelation = define("CreateRelation", Definition, "create_relation",
  { "name", "database_schema", "attributes", "constraints" })

---@class hecate.query.DropRelation : hecate.query.DefinitionStatement
---@field name string
---@field database_schema? string
---@field if_exists boolean
---@overload fun(fields: table): hecate.query.DropRelation
local DropRelation = define("DropRelation", Definition, "drop_relation", { "name", "database_schema", "if_exists" })

---@class hecate.query.RenameRelation : hecate.query.DefinitionStatement
---@field name string
---@field database_schema? string
---@field new_name string  in the same database schema
---@overload fun(fields: table): hecate.query.RenameRelation
local RenameRelation = define("RenameRelation", Definition, "rename_relation", { "name", "database_schema", "new_name" })

---@class hecate.query.AlterRelation : hecate.query.DefinitionStatement
---@field name string
---@field database_schema? string
---@field alterations hecate.query.NodeList  non-empty, applied in order
---@overload fun(fields: table): hecate.query.AlterRelation
local AlterRelation = define("AlterRelation", Definition, "alter_relation", { "name", "database_schema", "alterations" })

---@class hecate.query.CreateIndex : hecate.query.DefinitionStatement
---@field name string  the index
---@field relation_name string
---@field database_schema? string
---@field keys hecate.query.NodeList  non-empty `index_key` nodes
---@field unique boolean
---@overload fun(fields: table): hecate.query.CreateIndex
local CreateIndex = define("CreateIndex", Definition, "create_index",
  { "name", "relation_name", "database_schema", "keys", "unique" })

---@class hecate.query.DropIndex : hecate.query.DefinitionStatement
---@field name string  the index
---@field relation_name string  the relation it belongs to (MySQL and SQL Server need it)
---@field database_schema? string
---@field if_exists boolean
---@overload fun(fields: table): hecate.query.DropIndex
local DropIndex = define("DropIndex", Definition, "drop_index", { "name", "relation_name", "database_schema", "if_exists" })

---@class hecate.query.RawDefinition : hecate.query.DefinitionStatement
---@field text string  written as it is by the translator; no parameter
---@overload fun(fields: table): hecate.query.RawDefinition
local RawDefinition = define("RawDefinition", Definition, "raw_definition", { "text" })

for _, class in ipairs({ AttributeDefinition, PrimaryKey, Unique, ForeignKey, Check, IndexKey, AddAttribute, DropAttribute,
  RenameAttribute, AlterAttribute, AddConstraint, DropConstraint, CreateRelation, DropRelation, RenameRelation, AlterRelation, CreateIndex, DropIndex,
  RawDefinition }) do
  core.finalise(class)
end

-- Helpers ----------------------------------------------------------------------------------------------------------------

--- Reads a boolean option, `false` when absent.
local function flag(operation, options, key)
  local value = options[key]
  if value == nil then return false end
  if type(value) ~= "boolean" then
    invalid(operation, "invalid_operand", ("option %s must be a boolean, got %s"):format(key, type(value)))
  end
  return value
end

--- Reads the name and the database schema of a relation given as a name or as the namespace of an unaliased relation.
---@return string name
---@return string? database_schema
local function target(operation, relation)
  if type(relation) == "string" then return check_name(operation, "relation name", relation), nil end
  local tree = node.namespace_node(relation)
  if tree ~= nil and core.is_instance_of(tree, Relation) then
    local found = tree --[[@as hecate.query.Relation]]
    if found.alias ~= nil then
      invalid(operation, "aliased_target", ("the relation is not renamed here (it is %q as %q)"):format(found.name, found.alias))
    end
    return found.name, found.database_schema
  end
  ---@type string
  local got = type(relation)
  if tree ~= nil then
    got = "a derived table"
  elseif core.is_instance_of(relation, Node) then
    got = "a " .. (relation --[[@as hecate.query.Node]]).kind .. " node"
  end
  invalid(operation, "not_a_relation", "the relation must be a name or a relation made by query.relation(...), got " .. got)
  return "", nil
end

--- Checks a non-empty array of distinct attribute names and returns them as a list.
local function name_list(operation, what, names)
  if type(names) ~= "table" or core.is_instance_of(names, Node) then
    invalid(operation, "invalid_operand", what .. " must be an array of names, got " .. type(names))
  end
  local count = node.sequence_length(operation, names, what)
  if count == 0 then invalid(operation, "empty_list", "at least one attribute name is required in " .. what) end
  local list, seen = {}, {}
  for index = 1, count do
    local name = names[index]
    check_name(operation, "attribute name", name)
    if seen[name] then
      invalid_name(operation, "duplicate_name", ("attribute %q is named twice in %s"):format(name, what), { value = name })
    end
    seen[name] = true
    list[index] = name
  end
  return NodeList(list)
end

--- The longest string of a constant, in bytes: a literal of a default or a check is short; a longer text belongs in the data.
local MAX_CONSTANT <const> = 4096

--- Turns a `parameter` into a `constant` after checking its value: a string is valid UTF-8, without NUL, of at most 4096 bytes
--- (`invalid_constant`; the message never echoes the value).
local function make_constant(operation, parameter)
  local value = parameter.value
  if type(value) == "string" then
    if value:find("\0", 1, true) then
      invalid(operation, "invalid_constant", "a constant string must not contain NUL")
    end
    if #value > MAX_CONSTANT then
      invalid(operation, "invalid_constant", ("a constant string is at most %d bytes, got %d"):format(MAX_CONSTANT, #value), { length = #value })
    end
    if not utf8.len(value) then
      invalid(operation, "invalid_constant", "a constant string must be valid UTF-8")
    end
  end
  return expression.Constant({ value = value })
end

--- Returns `root` with every `parameter` replaced by a `constant` (checked): a definition binds nothing. Nodes without
--- parameter below them are shared, not copied.
local function constants(operation, root)
  local done = {}
  local function convert(current)
    local cached = done[current]
    if cached ~= nil then return cached end
    local result = current
    if current.kind == "parameter" then
      result = make_constant(operation, current)
    else
      local fields, modified = {}, false
      for _, name in ipairs(current.field_names) do
        local value = current[name]
        if type(value) == "table" and node.is_node(value) then
          local replaced = convert(value)
          if replaced ~= value then modified = true end
          fields[name] = replaced
        elseif type(value) == "table" and core.is_instance_of(value, NodeList) then
          local items, list_modified = {}, false
          for index, item in ipairs(value --[[@as any[] ]]) do
            if type(item) == "table" and node.is_node(item) then
              items[index] = convert(item)
              if items[index] ~= item then list_modified = true end
            else
              items[index] = item
            end
          end
          if list_modified then
            fields[name] = NodeList(items)
            modified = true
          else
            fields[name] = value
          end
        else
          fields[name] = value
        end
      end
      if modified then result = node.by_kind[current.kind](fields) end
    end
    done[current] = result
    return result
  end
  return convert(root)
end

--- Checks the default of an attribute: a literal, `query.null` or a `raw` fragment without placeholder. A literal (or a
--- `parameter`) becomes a `constant`.
local function check_default(operation, value)
  local kind = type(value)
  if kind == "boolean" or kind == "number" or kind == "string" then
    return make_constant(operation, expression.coerce(operation, value, "default", false))
  end
  if core.is_instance_of(value, Node) then
    local found = value --[[@as hecate.query.Node]]
    if found.kind == "null" or (found.kind == "raw" and #(found --[[@as hecate.query.Raw]]).parameters == 0) then return found end
    if found.kind == "raw" then
      invalid(operation, "placeholder_in_definition", "a default takes no parameter: a raw fragment has placeholders")
    end
    if found.kind == "parameter" then return make_constant(operation, found) end
    invalid(operation, "invalid_default", "a default is a literal, query.null or a raw fragment, got a " .. found.kind .. " node")
  end
  invalid(operation, "invalid_default", "a default is a literal, query.null or a raw fragment, got " .. kind)
  return value
end

local function check_type(operation, value)
  if not core.is_instance_of(value, DataType) then
    invalid(operation, "invalid_data_type", "the type must be a data type (query.definition.types.*), got " .. (core.is_instance_of(value, Node)
      and ("a " .. (value --[[@as hecate.query.Node]]).kind .. " node") or type(value)))
  end
  return value --[[@as hecate.query.DataType]]
end

local ACTIONS <const> = { no_action = true, restrict = true, cascade = true, set_null = true, set_default = true }

local function constraint_name(operation, options)
  if options.name == nil then return nil end
  return check_name(operation, "constraint name", options.name)
end

-- Attribute definitions --------------------------------------------------------------------------------------------------

--- Returns the definition of one attribute of a relation: its name, its type and its options.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_data_type`, `invalid_default`, `placeholder_in_definition`,
--- `invalid_constant`, `identity_misuse`, `unknown_option`, `invalid_operand`) or `hecate.query.InvalidNameError` (`invalid_name`).
--- Complexity: time O(n), space O(1)
--- n number of bytes of a string default (0 for any other default)
---@param name string
---@param attribute_type hecate.query.DataType  one of `query.definition.types`
---@param options? { not_null?: boolean, default?: hecate.query.Expression|boolean|number|string, identity?: boolean }
---   `default` is a literal (it becomes a `constant`, written inline), `query.null` or `query.raw(text)` without placeholder; `identity` asks
---   the database to generate the value (an integer attribute, without default)
---@return hecate.query.AttributeDefinition definition
function public.attribute_definition(name, attribute_type, options)
  local operation = "query.definition.attribute_definition"
  check_name(operation, "attribute name", name)
  check_type(operation, attribute_type)
  options = read_options(operation, options, { not_null = true, default = true, identity = true })
  local default
  if options.default ~= nil then default = check_default(operation, options.default) end
  local identity = flag(operation, options, "identity")
  if identity then
    if attribute_type.kind ~= "integer_type" then
      invalid(operation, "identity_misuse", ("identity needs an integer type, %q is a %s"):format(name, attribute_type.kind))
    end
    if default ~= nil then invalid(operation, "identity_misuse", ("%q is an identity: it has no default"):format(name)) end
  end
  return AttributeDefinition({
    name = name, type = attribute_type, not_null = flag(operation, options, "not_null"), default = default, identity = identity,
  })
end

-- Constraints ------------------------------------------------------------------------------------------------------------

--- Returns the primary key over `attribute_names`; a relation has at most one. Its attributes are never null (the translator
--- adds what the dialect needs).
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `unknown_option`) or
--- `hecate.query.InvalidNameError` (`invalid_name`, `duplicate_name`).
--- Complexity: time O(n), space O(n)
--- n number of attribute names
---@param attribute_names string[]  at least one, distinct
---@param options? { name?: string }  the name of the constraint
---@return hecate.query.PrimaryKey
function public.primary_key(attribute_names, options)
  local operation = "query.definition.primary_key"
  options = read_options(operation, options, { name = true })
  return PrimaryKey({ constraint_name = constraint_name(operation, options),
    attribute_names = name_list(operation, "the primary key", attribute_names) })
end

--- Returns the unique constraint over `attribute_names`.
---
--- Raises as `primary_key`.
--- Complexity: time O(n), space O(n)
--- n number of attribute names
---@param attribute_names string[]  at least one, distinct
---@param options? { name?: string }
---@return hecate.query.Unique
function public.unique(attribute_names, options)
  local operation = "query.definition.unique"
  options = read_options(operation, options, { name = true })
  return Unique({ constraint_name = constraint_name(operation, options),
    attribute_names = name_list(operation, "the unique constraint", attribute_names) })
end

--- Returns the foreign key from `attribute_names` to `referenced_attribute_names` of `referenced` (a name, or a relation made
--- by `query.relation`, for its database schema). The actions default to
--- `no_action`. The referenced attributes are not checked here (the referenced relation may be created later in the migration).
---
--- Raises `hecate.query.InvalidExpressionError` (`arity_mismatch`, `invalid_action`, `not_a_relation`, `aliased_target`,
--- `empty_list`, `invalid_operand`, `unknown_option`) or `hecate.query.InvalidNameError`.
--- Complexity: time O(n + m), space O(n + m)
--- n number of attribute names
--- m number of referenced attribute names
---@param attribute_names string[]
---@param referenced string|hecate.query.RelationNamespace  the referenced relation: a name or a relation (for its database schema)
---@param referenced_attribute_names string[]  as many as `attribute_names`
---@param options? { name?: string, on_delete?: string, on_update?: string }  an action is `no_action`, `restrict`, `cascade`,
---   `set_null` or `set_default`
---@return hecate.query.ForeignKey
function public.foreign_key(attribute_names, referenced, referenced_attribute_names, options)
  local operation = "query.definition.foreign_key"
  options = read_options(operation, options, { name = true, on_delete = true, on_update = true })
  local own = name_list(operation, "the foreign key", attribute_names)
  local theirs = name_list(operation, "the referenced attributes", referenced_attribute_names)
  if #own ~= #theirs then
    invalid(operation, "arity_mismatch", ("the foreign key has %d attributes but references %d"):format(#own, #theirs),
      { arity = #own, referenced = #theirs })
  end
  local name, database_schema = target(operation, referenced)
  local actions = {}
  for _, key in ipairs({ "on_delete", "on_update" }) do
    local action = options[key]
    if action == nil then action = "no_action" end
    if type(action) ~= "string" or not ACTIONS[action] then
      invalid(operation, "invalid_action", ("%s must be no_action, restrict, cascade, set_null or set_default, got %s"):format(
        key, node.type_name(action)), { value = node.type_name(action) })
    end
    actions[key] = action
  end
  return ForeignKey({
    constraint_name = constraint_name(operation, options), attribute_names = own, referenced_name = name,
    referenced_database_schema = database_schema, referenced_attribute_names = theirs, on_delete = actions.on_delete,
    on_update = actions.on_update,
  })
end

--- Refuses what a definition cannot hold in an expression: an aggregate, a sub-query, a raw fragment with placeholders.
local function check_definition_expression(operation, root, what)
  node.walk(root, function(visited)
    local kind = visited.kind
    if kind == "aggregate" then
      invalid(operation, "aggregate_misplaced", "the " .. what .. " contains an aggregate: a definition has no grouping")
    elseif kind == "scalar_query" or kind == "exists" or kind == "in_query" then
      invalid(operation, "subquery_in_definition", "the " .. what .. " contains a sub-query: a definition reads no other relation")
    elseif kind == "raw" and #(visited --[[@as hecate.query.Raw]]).parameters > 0 then
      invalid(operation, "placeholder_in_definition", "the " .. what .. " contains a raw fragment with placeholders")
    end
  end)
end

--- Returns the check constraint of `predicate`: a predicate over the attributes of the relation (qualified by its name, for
--- instance `query.relation("users").age`), without aggregate and without sub-query. A literal in it becomes a
--- `constant` node (the `parameter` nodes of the predicate are replaced), which the translator writes inline, escaped. A `raw`
--- fragment in it has no placeholder, and a `??` of its text is a `?` for the translator.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_predicate`, `missing_operand`, `aggregate_misplaced`,
--- `subquery_in_definition`, `placeholder_in_definition`, `invalid_constant`, `unknown_option`); `create_relation` checks the attributes it reads.
--- Complexity: time O(m + s), space O(m)
--- m number of nodes of the predicate, a shared node counted at each use
--- s number of bytes of the string constants of the predicate
---@param predicate hecate.query.Expression|boolean
---@param options? { name?: string }
---@return hecate.query.Check
function public.check(predicate, options)
  local operation = "query.definition.check"
  options = read_options(operation, options, { name = true })
  if core.is_instance_of(predicate, Node) and not expression.is_expression(predicate) then
    invalid(operation, "not_a_predicate", "predicate must be a predicate, got a " .. predicate.kind .. " node")
  end
  local checked = expression.coerce_predicate(operation, predicate, "predicate")
  check_definition_expression(operation, checked, "predicate")
  checked = constants(operation, checked)
  return Check({ constraint_name = constraint_name(operation, options), predicate = checked })
end

-- Relations --------------------------------------------------------------------------------------------------------------

--- Checks that every name of `names` is an attribute of the relation.
local function check_known(operation, known, names, what)
  for _, name in ipairs(names) do
    if not known[name] then
      invalid_name(operation, "unknown_attribute", ("%s names %q, which is not an attribute of the relation"):format(what, name),
        { value = name })
    end
  end
end

--- Checks the constraints given to `create_relation` or added by `alter_relation`: distinct constraint names, at most one primary
--- key, a check that reads only the relation. With `known` (the attribute definitions by name, `create_relation`) it also checks
--- that every attribute a constraint names or a check reads is defined, and that a `set_null` action has a nullable attribute;
--- `alter_relation` does not know the attributes of the relation, so it passes `nil` and the database checks those.
---@param operation string
---@param name string  the relation
---@param constraints hecate.query.Constraint[]
---@param known table<string, hecate.query.AttributeDefinition>?
local function check_constraints(operation, name, constraints, known)
  local constraint_names, primary_keys = {}, 0
  for _, constraint in ipairs(constraints) do
    local given = constraint.constraint_name
    if given ~= nil then
      if constraint_names[given] then
        invalid_name(operation, "duplicate_name", ("constraint %q is named twice"):format(given), { value = given })
      end
      constraint_names[given] = true
    end
    local kind = constraint.kind
    if kind == "check" then
      node.walk((constraint --[[@as hecate.query.Check]]).predicate, function(visited)
        if visited.kind == "attribute" then
          local read = visited --[[@as hecate.query.Attribute]]
          if read.qualifier ~= name then
            invalid(operation, "unknown_qualifier", ("the check reads %s.%s but the relation is %s"):format(read.qualifier, read.name, name),
              { value = read.qualifier })
          end
          if known then check_known(operation, known, { read.name }, "the check") end
        end
      end)
    else
      if known then check_known(operation, known, (constraint --[[@as hecate.query.PrimaryKey]]).attribute_names, "the " .. kind) end
      if kind == "primary_key" then
        primary_keys = primary_keys + 1
        if primary_keys > 1 then invalid(operation, "multiple_primary_keys", "a relation has one primary key") end
      elseif kind == "foreign_key" and known then
        for _, key in ipairs({ "on_delete", "on_update" }) do
          if constraint[key] == "set_null" then
            for _, attribute in ipairs((constraint --[[@as hecate.query.ForeignKey]]).attribute_names) do
              if known[attribute].not_null then
                invalid(operation, "invalid_action", ("%s is set_null but %q is not null"):format(key, attribute), { value = attribute })
              end
            end
          end
        end
      end
    end
  end
end

--- Returns the definition that creates the relation `relation` with its attributes and constraints, given in any order after
--- the name: `attribute_definition` nodes (at least one, distinct names), then `primary_key`, `unique`, `foreign_key` and `check`
--- nodes. Every attribute a constraint names or a check reads must be defined here; at most one primary key; constraint names
--- are distinct; a `set_null` action needs a nullable attribute.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `not_a_relation`, `aliased_target`,
--- `unknown_qualifier`, `multiple_primary_keys`, `invalid_action`) or `hecate.query.InvalidNameError` (`invalid_name`,
--- `duplicate_name`, `unknown_attribute`).
--- Complexity: time O(n + m), space O(n)
--- n number of attribute definitions and constraints
--- m number of attribute names of the constraints and of nodes of the check predicates
---@param relation string|hecate.query.RelationNamespace  the name, or a relation node (for its database schema, and to write checks as `users.age`)
---@param ... hecate.query.AttributeDefinition|hecate.query.Constraint
---@return hecate.query.CreateRelation
function public.create_relation(relation, ...)
  local operation = "query.definition.create_relation"
  local name, database_schema = target(operation, relation)
  local attributes, constraints, known = {}, {}, {}
  local count = node.argument_count(operation, "item", ...)
  local parts = { ... }
  for index = 1, count do
    local part = parts[index]
    if core.is_instance_of(part, AttributeDefinition) then
      if known[part.name] then
        invalid_name(operation, "duplicate_name", ("attribute %q is defined twice"):format(part.name), { value = part.name })
      end
      known[part.name] = part
      attributes[#attributes + 1] = part
    elseif core.is_instance_of(part, Constraint) then
      constraints[#constraints + 1] = part
    else
      invalid(operation, "invalid_operand", ("item %d must be an attribute definition or a constraint, got %s"):format(index,
        core.is_instance_of(part, Node) and ("a " .. (part --[[@as hecate.query.Node]]).kind .. " node") or type(part)))
    end
  end
  if #attributes == 0 then invalid(operation, "empty_list", "at least one attribute definition is required") end
  check_constraints(operation, name, constraints, known)
  return CreateRelation({
    name = name, database_schema = database_schema, attributes = NodeList(attributes), constraints = NodeList(constraints),
  })
end

--- Returns the definition that drops a relation (SQL `DROP TABLE`).
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `aliased_target`, `unknown_option`, `invalid_operand`) or
--- `hecate.query.InvalidNameError`.
--- Complexity: time O(1), space O(1)
---@param relation string|hecate.query.RelationNamespace
---@param options? { if_exists?: boolean }
---@return hecate.query.DropRelation
function public.drop_relation(relation, options)
  local operation = "query.definition.drop_relation"
  local name, database_schema = target(operation, relation)
  options = read_options(operation, options, { if_exists = true })
  return DropRelation({ name = name, database_schema = database_schema, if_exists = flag(operation, options, "if_exists") })
end

--- Returns the definition that renames a relation, in the same database schema.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `aliased_target`) or `hecate.query.InvalidNameError`
--- (`invalid_name`, `same_name`).
--- Complexity: time O(1), space O(1)
---@param relation string|hecate.query.RelationNamespace
---@param new_name string  a name different from the current one
---@return hecate.query.RenameRelation
function public.rename_relation(relation, new_name)
  local operation = "query.definition.rename_relation"
  local name, database_schema = target(operation, relation)
  check_name(operation, "new name", new_name)
  if new_name == name then invalid_name(operation, "same_name", ("the new name is the current one, %q"):format(name), { value = name }) end
  return RenameRelation({ name = name, database_schema = database_schema, new_name = new_name })
end

-- Alterations ------------------------------------------------------------------------------------------------------------

--- Returns the change that adds an attribute to a relation.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_operand`).
--- Complexity: time O(1), space O(1)
---@param definition hecate.query.AttributeDefinition  from `query.definition.attribute_definition`
---@return hecate.query.AddAttribute
function public.add_attribute(definition)
  if not core.is_instance_of(definition, AttributeDefinition) then
    invalid("query.definition.add_attribute", "invalid_operand", "the definition must come from query.definition.attribute_definition, got " .. type(definition))
  end
  return AddAttribute({ attribute = definition })
end

--- Returns the change that drops an attribute.
---
--- Raises `hecate.query.InvalidNameError` (`invalid_name`).
--- Complexity: time O(1), space O(1)
---@param name string
---@return hecate.query.DropAttribute
function public.drop_attribute(name)
  return DropAttribute({ name = check_name("query.definition.drop_attribute", "attribute name", name) })
end

--- Returns the change that renames an attribute.
---
--- Raises `hecate.query.InvalidNameError` (`invalid_name`, `same_name`).
--- Complexity: time O(1), space O(1)
---@param name string
---@param new_name string  a name different from the current one
---@return hecate.query.RenameAttribute
function public.rename_attribute(name, new_name)
  local operation = "query.definition.rename_attribute"
  check_name(operation, "attribute name", name)
  check_name(operation, "new name", new_name)
  if name == new_name then invalid_name(operation, "same_name", ("the new name is the current one, %q"):format(name), { value = name }) end
  return RenameAttribute({ name = name, new_name = new_name })
end

--- Returns the change that adds a constraint (`primary_key`, `unique`, `foreign_key` or `check`) to a relation. `alter_relation`
--- applies the checks of `create_relation` that do not need the attributes of the relation: distinct constraint names, one
--- primary key, a check that reads only the relation; the attributes it names are the database's to check.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_operand`).
--- Complexity: time O(1), space O(1)
---@param constraint hecate.query.Constraint  from `primary_key`, `unique`, `foreign_key` or `check`
---@return hecate.query.AddConstraint
function public.add_constraint(constraint)
  if not core.is_instance_of(constraint, Constraint) then
    invalid("query.definition.add_constraint", "invalid_operand", "the constraint must come from primary_key, unique, foreign_key or check, got " ..
      (core.is_instance_of(constraint, Node) and ("a " .. (constraint --[[@as hecate.query.Node]]).kind .. " node") or type(constraint)))
  end
  return AddConstraint({ constraint = constraint })
end

--- Returns the change that drops the constraint called `name`.
---
--- Raises `hecate.query.InvalidNameError` (`invalid_name`).
--- Complexity: time O(1), space O(1)
---@param name string  the name of the constraint
---@return hecate.query.DropConstraint
function public.drop_constraint(name)
  return DropConstraint({ name = check_name("query.definition.drop_constraint", "constraint name", name) })
end

--- Returns the change of the type, the nullability or the default of an attribute; what `changes` does not say stays as it is.
--- Identity is not alterable in this version.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list` when there is no change, `invalid_data_type`, `invalid_default`,
--- `placeholder_in_definition`, `invalid_constant`, `conflicting_options`, `unknown_option`, `invalid_operand`).
--- Complexity: time O(n), space O(1)
--- n number of bytes of a string default (0 for any other default)
---@param name string
---@param changes { type?: hecate.query.DataType, not_null?: boolean, default?: hecate.query.Expression|boolean|number|string, drop_default?: boolean }
---   `not_null = false` allows NULL again; `default` and `drop_default` exclude each other
---@return hecate.query.AlterAttribute
function public.alter_attribute(name, changes)
  local operation = "query.definition.alter_attribute"
  check_name(operation, "attribute name", name)
  changes = read_options(operation, changes, { type = true, not_null = true, default = true, drop_default = true })
  local new_type, default, not_null
  if changes.type ~= nil then new_type = check_type(operation, changes.type) end
  if changes.default ~= nil then default = check_default(operation, changes.default) end
  local drop_default = flag(operation, changes, "drop_default")
  if changes.not_null ~= nil then
    if type(changes.not_null) ~= "boolean" then
      invalid(operation, "invalid_operand", "option not_null must be a boolean, got " .. type(changes.not_null))
    end
    not_null = changes.not_null
  end
  if default ~= nil and drop_default then
    invalid(operation, "conflicting_options", "default and drop_default exclude each other")
  end
  if new_type == nil and default == nil and not_null == nil and not drop_default then
    invalid(operation, "empty_list", "at least one change is required")
  end
  return AlterAttribute({ name = name, type = new_type, not_null = not_null, default = default, drop_default = drop_default })
end

--- Returns the definition that alters a relation with `alterations`, applied in the order given. A dialect that allows one
--- change per statement (SQLite) gets one statement per change from its translator.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `not_a_relation`, `aliased_target`,
--- `unknown_qualifier`, `multiple_primary_keys`) or `hecate.query.InvalidNameError` (`duplicate_name` for a constraint added twice).
--- Complexity: time O(n + m), space O(n)
--- n number of alterations
--- m number of nodes of the check predicates of the constraints added
---@param relation string|hecate.query.RelationNamespace
---@param ... hecate.query.Alteration  at least one: `add_attribute`, `drop_attribute`, `rename_attribute`, `alter_attribute`, `add_constraint`, `drop_constraint`
---@return hecate.query.AlterRelation
function public.alter_relation(relation, ...)
  local operation = "query.definition.alter_relation"
  local name, database_schema = target(operation, relation)
  local count = select("#", ...)
  if count == 0 then invalid(operation, "empty_list", "at least one alteration is required") end
  node.argument_count(operation, "alteration", ...)
  local given, list = { ... }, {}
  for index = 1, count do
    local item = given[index]
    if not core.is_instance_of(item, Alteration) then
      invalid(operation, "invalid_operand", ("alteration %d must come from add_attribute, drop_attribute, rename_attribute, alter_attribute, add_constraint or drop_constraint, got %s")
        :format(index, core.is_instance_of(item, Node) and ("a " .. (item --[[@as hecate.query.Node]]).kind .. " node") or type(item)))
    end
    list[index] = item
  end
  local added = {}
  for _, item in ipairs(list) do
    if item.kind == "add_constraint" then added[#added + 1] = item.constraint end
  end
  check_constraints(operation, name, added, nil)
  return AlterRelation({ name = name, database_schema = database_schema, alterations = NodeList(list) })
end

-- Indexes ----------------------------------------------------------------------------------------------------------------

--- Turns a key of an index into an `index_key`: a name (ascending) or an ordered attribute of the relation.
local function index_key(operation, relation_name, key, index)
  if type(key) == "string" then
    return IndexKey({ name = check_name(operation, "attribute name", key), direction = "ascending" })
  end
  if core.is_instance_of(key, expression.Expression) and (key --[[@as hecate.query.Expression]]).kind == "order_key" then
    local order = key --[[@as hecate.query.Node]]
    ---@cast order hecate.query.Node
    local operand = (order --[[@as table]]).operand --[[@as hecate.query.Attribute]]
    if operand.kind ~= "attribute" then
      invalid(operation, "invalid_operand", ("key %d orders %s: an index key is an attribute"):format(index, operand.kind))
    end
    if operand.qualifier ~= relation_name then
      invalid(operation, "unknown_qualifier", ("key %d reads %s.%s but the index is on %s"):format(index, operand.qualifier,
        operand.name, relation_name), { value = operand.qualifier })
    end
    if (order --[[@as table]]).nulls ~= nil then
      invalid(operation, "invalid_operand", ("key %d orders NULLs: an index key has a direction only"):format(index))
    end
    return IndexKey({ name = operand.name, direction = (order --[[@as table]]).direction })
  end
  invalid(operation, "invalid_operand", ("key %d must be an attribute name or an ordered attribute of the relation, got %s"):format(
    index, core.is_instance_of(key, Node) and ("a " .. (key --[[@as hecate.query.Node]]).kind .. " node") or type(key)))
  return key
end

--- Returns the definition that creates the index `name` on `relation` over `keys`.
---
--- Raises `hecate.query.InvalidExpressionError` (`empty_list`, `invalid_operand`, `unknown_qualifier`, `not_a_relation`,
--- `aliased_target`, `unknown_option`) or `hecate.query.InvalidNameError` (`invalid_name`, `duplicate_name`).
--- Complexity: time O(n), space O(n)
--- n number of keys
---@param name string  the index
---@param relation string|hecate.query.RelationNamespace
---@param keys (string|hecate.query.Expression)[]  at least one, distinct attributes: a name (ascending) or `relation.attribute:descending()`
---@param options? { unique?: boolean }
---@return hecate.query.CreateIndex
function public.create_index(name, relation, keys, options)
  local operation = "query.definition.create_index"
  check_name(operation, "index name", name)
  local relation_name, database_schema = target(operation, relation)
  options = read_options(operation, options, { unique = true })
  if type(keys) ~= "table" or core.is_instance_of(keys, Node) then
    invalid(operation, "invalid_operand", "keys must be an array, got " .. type(keys))
  end
  local count = node.sequence_length(operation, keys, "keys")
  if count == 0 then invalid(operation, "empty_list", "at least one key is required") end
  local list, seen = {}, {}
  for index = 1, count do
    local key = keys[index]
    local converted = index_key(operation, relation_name, key, index)
    if seen[converted.name] then
      invalid_name(operation, "duplicate_name", ("attribute %q is a key twice"):format(converted.name), { value = converted.name })
    end
    seen[converted.name] = true
    list[index] = converted
  end
  return CreateIndex({
    name = name, relation_name = relation_name, database_schema = database_schema, keys = NodeList(list),
    unique = flag(operation, options, "unique"),
  })
end

--- Returns the definition that drops the index `name` of `relation`.
---
--- Raises `hecate.query.InvalidExpressionError` (`not_a_relation`, `aliased_target`, `unknown_option`) or
--- `hecate.query.InvalidNameError`.
--- Complexity: time O(1), space O(1)
---@param name string
---@param relation string|hecate.query.RelationNamespace  the relation the index belongs to
---@param options? { if_exists?: boolean }
---@return hecate.query.DropIndex
function public.drop_index(name, relation, options)
  local operation = "query.definition.drop_index"
  check_name(operation, "index name", name)
  local relation_name, database_schema = target(operation, relation)
  options = read_options(operation, options, { if_exists = true })
  return DropIndex({
    name = name, relation_name = relation_name, database_schema = database_schema, if_exists = flag(operation, options, "if_exists"),
  })
end

-- Raw --------------------------------------------------------------------------------------------------------------------

--- Returns the raw definition `text`, which a translator writes as it is: the explicit way out for what the vocabulary does
--- not name. It takes no parameter (a `?` is text), and it is the author's to write for the dialect that runs it.
---
--- Raises `hecate.query.InvalidExpressionError` (`invalid_text`: not a string, empty, a NUL, not valid UTF-8, more than 65536
--- bytes).
--- Complexity: time O(n), space O(1)
--- n number of bytes of `text`
---@param text string  non-empty, valid UTF-8, no NUL, at most 65536 bytes
---@return hecate.query.RawDefinition
function public.raw_definition(text)
  expression.check_text("query.definition.raw_definition", text)
  return RawDefinition({ text = text })
end

public.types = data_type.public.types

M.DefinitionStatement = Definition
M.Constraint = Constraint
M.Alteration = Alteration
return M
