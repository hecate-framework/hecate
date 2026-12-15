-- The shared core of the translators from the query expression tree (`hecate.query`) to a dialect (data-access.md,
-- "Translation to a dialect"; ADR 0026). A `Translator` is a visitor over the nodes (`node:accept(visitor)`): it writes the
-- text of the statement and numbers the bound parameters; what differs between dialects (identifier quoting, placeholders,
-- literals, data types, ...) is a method that a dialect overrides (`hecate.sql.dialect.postgresql`).
--
-- Rules every dialect inherits (invariants of the package):
--   * parameters are bound, never interpolated: a `parameter` node is a placeholder, its value goes to `parameters`;
--     the only text written from a value is a `constant` node of a definition (escaped), the validated integer of
--     `LIMIT`/`OFFSET` and the one ASCII character of `LIKE ... ESCAPE`;
--   * parameters are numbered in a depth-first, left-to-right walk of the tree (the fields in the order of the README of
--     `query`), whatever the order of the clauses in the text; a node shared twice is one parameter;
--   * every identifier is quoted by `quote_identifier`, which doubles the quote character;
--   * translation is deterministic: the same tree gives the same text.
global <const> require, type, ipairs, pairs, error, table, tostring, math

local core = require("hecate.core")
local query = require("hecate.query")
local errors = require("hecate.sql.errors")

--- One statement ready for a driver.
---@class hecate.sql.Statement_
---@field text string  SQL with the placeholders of the dialect
---@field parameters any[]  the bound values, by placeholder number

--- A translator for one dialect. Use `translate`; a dialect subclasses it and overrides the hooks.
---@class hecate.sql.Translator
---@field name string  the dialect name (`postgresql`)
local Translator = core.class("Translator")

--- Raises a `TranslationError`.
---@param translator hecate.sql.Translator
---@param reason string
---@param message string
---@param context? table
local function refuse(translator, reason, message, context)
  context = context or {}
  context.reason, context.dialect = reason, translator.name
  error(errors.TranslationError("sql.Translator: " .. message, { context = context }), 0)
end

-- Hooks of a dialect ---------------------------------------------------------------------------------------------------

--- Quotes an identifier and doubles the quote character. A dialect implements it.
---@param name string
---@return string
function Translator:quote_identifier(name) refuse(self, "unsupported_dialect", "quote_identifier is not implemented") return name end

--- The placeholder of the parameter number `index`. A dialect implements it.
---@param index integer
---@return string
function Translator:placeholder(index) refuse(self, "unsupported_dialect", "placeholder is not implemented") return "" end

--- A string written inline and escaped (definitions only). A dialect implements it.
---@param value string
---@return string
function Translator:string_literal(value) refuse(self, "unsupported_dialect", "string_literal is not implemented") return value end

--- A boolean written inline.
---@param value boolean
---@return string
function Translator:boolean_literal(value) return value and "TRUE" or "FALSE" end

--- The name of a portable data type (a `hecate.query` type node) in the dialect. A dialect implements it.
---@param node any
---@return string
function Translator:type_name(node) refuse(self, "unsupported_dialect", "type_name is not implemented", { kind = node.kind }) return "" end

--- The words after the type of an identity attribute. A dialect implements it.
---@return string
function Translator:identity_clause() refuse(self, "unsupported_dialect", "identity_clause is not implemented") return "" end

-- Helpers --------------------------------------------------------------------------------------------------------------

--- Quotes `name`, refusing a NUL (the builders already refuse it; a node built directly is not validated).
---@param name any
---@return string
function Translator:identifier(name)
  if type(name) ~= "string" or name == "" or name:find("%z") then
    refuse(self, "invalid_text", "an identifier must be a non-empty string without NUL")
  end
  return self:quote_identifier(name)
end

---@param names any  a `NodeList` of strings
---@return string
function Translator:identifier_list(names)
  local parts = {}
  for index, name in ipairs(names) do parts[index] = self:identifier(name) end
  return table.concat(parts, ", ")
end

--- `"schema"."name"`, or `"name"`.
---@param name string
---@param database_schema? string
---@return string
function Translator:qualified(name, database_schema)
  if database_schema ~= nil then return self:identifier(database_schema) .. "." .. self:identifier(name) end
  return self:identifier(name)
end

--- A literal of a definition, written inline and escaped (the one place a value becomes text).
---@param value boolean|number|string
---@return string
function Translator:literal(value)
  local kind = type(value)
  if kind == "string" then
    if value:find("%z") then refuse(self, "invalid_text", "a constant must not contain NUL") end
    return self:string_literal(value)
  elseif kind == "boolean" then
    return self:boolean_literal(value)
  elseif kind == "number" then
    local text
    if math.type(value) == "integer" then
      text = ("%d"):format(value)
    else
      if value ~= value or value == math.huge or value == -math.huge then
        refuse(self, "invalid_text", "a constant must be a finite number")
      end
      -- `%.17g` round-trips a double; the decimal point is forced to '.', whatever the locale of the process.
      text = ("%.17g"):format(value):gsub(",", ".")
    end
    if value < 0 then return "(" .. text .. ")" end
    return text
  end
  refuse(self, "invalid_text", "a constant is a boolean, a number or a string")
  return ""
end

--- A count of `LIMIT` or `OFFSET`: a non-negative integer, written as such.
---@param count any
---@return string
function Translator:count(count)
  local integer = math.tointeger(count)
  if integer == nil or integer < 0 then refuse(self, "invalid_text", "a limit or an offset is a non-negative integer") end
  return ("%d"):format(integer)
end

--- Numbers the parameters of `root` in a depth-first, left-to-right walk (a stack; a node reached twice is walked once).
---@param root any
function Translator:number_parameters(root)
  local numbers, values = {}, {}
  local seen, stack, top = {}, { root }, 1
  while top > 0 do
    local current = stack[top]
    stack[top] = nil
    top = top - 1
    if not seen[current] then
      seen[current] = true
      if current.kind == "parameter" then
        values[#values + 1] = current.value
        numbers[current] = #values
      else
        local children = current:children()
        for index = #children, 1, -1 do
          top = top + 1
          stack[top] = children[index]
        end
      end
    end
  end
  self._numbers, self._values = numbers, values
end

-- Expressions ----------------------------------------------------------------------------------------------------------

local COMPARISON <const> = {
  equals = "=", not_equals = "<>", less_than = "<", less_than_or_equal = "<=", greater_than = ">",
  greater_than_or_equal = ">=",
}
local ARITHMETIC <const> = { plus = "+", minus = "-", times = "*", divided_by = "/", modulo = "%" }
local AGGREGATE <const> = {
  count = "COUNT", count_distinct = "COUNT", sum = "SUM", average = "AVG", minimum = "MIN", maximum = "MAX",
}

--- How tightly an expression binds, to write the parentheses that its context needs and no others. A fragment of `raw` text
--- has unknown precedence (0): it is always parenthesised as an operand.
---@param node any
---@return integer
local function precedence(node)
  local kind = node.kind
  if kind == "disjunction" then return 1 end
  if kind == "conjunction" then return 2 end
  if kind == "negation" then return 3 end
  if kind == "comparison" or kind == "is_null" or kind == "between" or kind == "in_list" or kind == "like"
    or kind == "in_query" then return 4 end
  if kind == "arithmetic" then
    return (node.operator == "plus" or node.operator == "minus") and 6 or 7
  end
  if kind == "raw" then return 0 end
  return 10
end

--- The text of an expression.
---@param node any
---@return string
function Translator:expression(node) return node:accept(self._visitor) end

--- The text of `node` as an operand of an operator of precedence `parent`, parenthesised when it binds no tighter.
---@param node any
---@param parent integer
---@return string
function Translator:operand(node, parent)
  local text = node:accept(self._visitor)
  if precedence(node) <= parent then return "(" .. text .. ")" end
  return text
end

--- An item of a projection or of `RETURNING`: an expression, or `expression AS name` for a `rename`.
---@param node any
---@return string
function Translator:item(node)
  if node.kind == "rename" then
    return self:expression(node.operand) .. " AS " .. self:identifier(node.name)
  end
  return self:expression(node)
end

---@param list any
---@param convert fun(self: hecate.sql.Translator, node: any): string
---@param separator string
---@return string
function Translator:join_list(list, convert, separator)
  local parts = {}
  for index, node in ipairs(list) do parts[index] = convert(self, node) end
  return table.concat(parts, separator)
end

local function plain(self, node) return self:expression(node) end

-- Queries --------------------------------------------------------------------------------------------------------------

local STAGE <const> = { selection = 1, grouping = 2, having = 3, projection = 4, distinct = 5, ordering = 6, offset = 7, limit = 8 }
local SET_OPERATORS <const> = { union = "UNION", intersection = "INTERSECT", difference = "EXCEPT" }

---@param node any  a `relation`
---@param with_alias boolean
---@return string
function Translator:relation_reference(node, with_alias)
  local text = self:qualified(node.name, node.database_schema)
  if with_alias and node.alias ~= nil then text = text .. " AS " .. self:identifier(node.alias) end
  return text
end

---@param node any  a relation, a join or a renamed query
---@param right boolean  the right side of a join: a nested join is parenthesised
---@return string
function Translator:source(node, right)
  local kind = node.kind
  if kind == "relation" then return self:relation_reference(node, true) end
  if kind == "join" then
    local text = self:join(node)
    return right and ("(" .. text .. ")") or text
  end
  if kind == "renamed_query" then
    return "(" .. self:select(node.input) .. ") AS " .. self:identifier(node.alias)
  end
  refuse(self, "unsupported_shape", "a source of FROM is a relation, a join or a renamed query, got " .. kind,
    { kind = kind })
  return ""
end

local JOINS <const> = { inner = "INNER JOIN", left = "LEFT JOIN", right = "RIGHT JOIN", full = "FULL JOIN", cross = "CROSS JOIN" }

---@param node any  a `join`
---@return string
function Translator:join(node)
  local text = self:source(node.left, false) .. " " .. JOINS[node.join_type] .. " " .. self:source(node.right, true)
  if node.join_type ~= "cross" then text = text .. " ON " .. self:expression(node.on) end
  return text
end

---@param node any  a `union`, `intersection` or `difference`
---@return string
function Translator:set_operation(node)
  return "(" .. self:select(node.left) .. ") " .. SET_OPERATORS[node.kind] .. (node.all and " ALL" or "") .. " ("
    .. self:select(node.right) .. ")"
end

--- The text of a query. The layers of the chain (`selection`, `grouping`, `having`, `projection`, `distinct`, `ordering`,
--- `offset`, `limit`) become the clauses of one `SELECT` while they come in the order of the clauses of SQL
--- (WHERE, GROUP BY, HAVING, SELECT, DISTINCT, ORDER BY, OFFSET, LIMIT); two selections (or two havings) are joined with AND,
--- an outer ordering replaces an inner one. A layer out of that order would need a derived table with an alias the tree does
--- not give, so it is refused (`unsupported_shape`): `rename` the inner query.
---@param node any  a query
---@return string
function Translator:select(node)
  local layers, base = {}, node
  while STAGE[base.kind] ~= nil do
    layers[#layers + 1] = base
    base = base.input
  end
  local is_set = SET_OPERATORS[base.kind] ~= nil
  local stage, wheres, havings, grouping, projection, distinct, ordering, offset, limit = 0, {}, {}, nil, nil, false, nil, nil, nil
  for index = #layers, 1, -1 do
    local layer = layers[index]
    local kind, rank = layer.kind, STAGE[layer.kind]
    if base.kind == "with" or (is_set and rank < 7) then
      refuse(self, "unsupported_shape", ("a %s over a %s: rename the query first"):format(kind, base.kind), { kind = kind })
    end
    if kind == "selection" and stage == 1 then
      wheres[#wheres + 1] = layer.predicate
    elseif kind == "having" and stage == 3 then
      havings[#havings + 1] = layer.predicate
    elseif kind == "ordering" and stage == 6 then
      ordering = layer
    elseif kind == "distinct" and stage == 5 then
      distinct = true
    elseif rank > stage then
      stage = rank
      if kind == "selection" then wheres[1] = layer.predicate
      elseif kind == "grouping" then grouping = layer
      elseif kind == "having" then havings[1] = layer.predicate
      elseif kind == "projection" then projection = layer
      elseif kind == "distinct" then distinct = true
      elseif kind == "ordering" then ordering = layer
      elseif kind == "offset" then offset = layer.count
      else limit = layer.count end
    else
      refuse(self, "unsupported_shape",
        ("a %s after a clause that comes later in SQL: rename the inner query to make a derived table"):format(kind),
        { kind = kind })
    end
  end

  local tail = ""
  if limit ~= nil then tail = tail .. " LIMIT " .. self:count(limit) end
  if offset ~= nil then tail = tail .. " OFFSET " .. self:count(offset) end
  if is_set then return self:set_operation(base) .. tail end
  if base.kind == "with" then return self:with(base) end

  local parts = { distinct and "SELECT DISTINCT" or "SELECT" }
  parts[#parts + 1] = projection ~= nil and self:join_list(projection.items, Translator.item, ", ") or "*"
  parts[#parts + 1] = "FROM " .. self:source(base, false)
  if #wheres > 0 then parts[#parts + 1] = "WHERE " .. self:conjunction_of(wheres) end
  if grouping ~= nil then parts[#parts + 1] = "GROUP BY " .. self:join_list(grouping.keys, plain, ", ") end
  if #havings > 0 then parts[#parts + 1] = "HAVING " .. self:conjunction_of(havings) end
  if ordering ~= nil then parts[#parts + 1] = "ORDER BY " .. self:join_list(ordering.keys, plain, ", ") end
  return table.concat(parts, " ") .. tail
end

--- One predicate, or several joined with AND.
---@param predicates any[]
---@return string
function Translator:conjunction_of(predicates)
  if #predicates == 1 then return self:expression(predicates[1]) end
  local parts = {}
  for index, predicate in ipairs(predicates) do parts[index] = self:operand(predicate, 2) end
  return table.concat(parts, " AND ")
end

---@param node any  a `with`
---@return string
function Translator:with(node)
  local recursive, parts = false, {}
  for index, definition in ipairs(node.definitions) do
    recursive = recursive or definition.recursive
    local columns = #definition.attribute_names > 0 and (" (" .. self:identifier_list(definition.attribute_names) .. ")") or ""
    parts[index] = self:identifier(definition.name) .. columns .. " AS (" .. self:select(definition.definition) .. ")"
  end
  return "WITH " .. (recursive and "RECURSIVE " or "") .. table.concat(parts, ", ") .. " " .. self:select(node.body)
end

-- Data manipulation ----------------------------------------------------------------------------------------------------

---@param node any
---@return string
function Translator:returning(node)
  if node.returning_items == nil then return "" end
  return " RETURNING " .. self:join_list(node.returning_items, Translator.item, ", ")
end

---@param node any
---@return string
function Translator:where_clause(node)
  if node.predicate ~= nil then return " WHERE " .. self:expression(node.predicate) end
  if node.unrestricted ~= true then
    refuse(self, "unrestricted_statement",
      ("an %s without where() or all_rows() is refused: say which tuples it concerns"):format(node.kind), { kind = node.kind })
  end
  return ""
end

-- Definitions ----------------------------------------------------------------------------------------------------------

---@param node any  a `constant`, `null` or `raw` default
---@return string
function Translator:default_value(node)
  if node.kind == "raw" then return "(" .. self:expression(node) .. ")" end
  return self:expression(node)
end

local ACTIONS <const> = {
  no_action = "NO ACTION", restrict = "RESTRICT", cascade = "CASCADE", set_null = "SET NULL", set_default = "SET DEFAULT",
}

---@param node any  an `attribute_definition`
---@return string
function Translator:attribute_definition(node)
  local text = self:identifier(node.name) .. " " .. self:type_name(node.type)
  if node.identity then text = text .. " " .. self:identity_clause() end
  if node.not_null then text = text .. " NOT NULL" end
  if node.default ~= nil then text = text .. " DEFAULT " .. self:default_value(node.default) end
  return text
end

---@param node any  a constraint
---@return string
function Translator:constraint(node)
  local text = node.constraint_name ~= nil and ("CONSTRAINT " .. self:identifier(node.constraint_name) .. " ") or ""
  local kind = node.kind
  if kind == "primary_key" then
    return text .. "PRIMARY KEY (" .. self:identifier_list(node.attribute_names) .. ")"
  elseif kind == "unique" then
    return text .. "UNIQUE (" .. self:identifier_list(node.attribute_names) .. ")"
  elseif kind == "foreign_key" then
    return text .. "FOREIGN KEY (" .. self:identifier_list(node.attribute_names) .. ") REFERENCES "
      .. self:qualified(node.referenced_name, node.referenced_database_schema) .. " ("
      .. self:identifier_list(node.referenced_attribute_names) .. ") ON DELETE " .. ACTIONS[node.on_delete]
      .. " ON UPDATE " .. ACTIONS[node.on_update]
  elseif kind == "check" then
    return text .. "CHECK (" .. self:expression(node.predicate) .. ")"
  end
  refuse(self, "unsupported_shape", "unknown constraint " .. tostring(kind), { kind = kind })
  return ""
end

--- The statements of an `alter_relation`: one per alteration (a renamed attribute cannot share a statement).
---@param node any
---@return string[]
function Translator:alter_relation(node)
  local statements = {}
  local prefix = "ALTER TABLE " .. self:qualified(node.name, node.database_schema) .. " "
  for _, alteration in ipairs(node.alterations) do
    local kind, action = alteration.kind, nil
    if kind == "add_attribute" then
      action = "ADD COLUMN " .. self:attribute_definition(alteration.attribute)
    elseif kind == "drop_attribute" then
      action = "DROP COLUMN " .. self:identifier(alteration.name)
    elseif kind == "rename_attribute" then
      action = "RENAME COLUMN " .. self:identifier(alteration.name) .. " TO " .. self:identifier(alteration.new_name)
    elseif kind == "alter_attribute" then
      local column, actions = "ALTER COLUMN " .. self:identifier(alteration.name) .. " ", {}
      if alteration.type ~= nil then actions[#actions + 1] = column .. "TYPE " .. self:type_name(alteration.type) end
      if alteration.not_null ~= nil then
        actions[#actions + 1] = column .. (alteration.not_null and "SET NOT NULL" or "DROP NOT NULL")
      end
      if alteration.default ~= nil then
        actions[#actions + 1] = column .. "SET DEFAULT " .. self:default_value(alteration.default)
      elseif alteration.drop_default then
        actions[#actions + 1] = column .. "DROP DEFAULT"
      end
      action = table.concat(actions, ", ")
    else
      refuse(self, "unsupported_shape", "unknown alteration " .. tostring(kind), { kind = kind })
    end
    statements[#statements + 1] = prefix .. action
  end
  return statements
end

-- The visitor ----------------------------------------------------------------------------------------------------------

local HANDLERS <const> = {}

for kind in pairs(STAGE) do HANDLERS[kind] = Translator.select end
for kind in pairs(SET_OPERATORS) do HANDLERS[kind] = Translator.select end
HANDLERS.renamed_query = function(self, node) return "(" .. self:select(node.input) .. ") AS " .. self:identifier(node.alias) end
HANDLERS.with = Translator.select
HANDLERS.relation = Translator.select
HANDLERS.join = Translator.select

function HANDLERS.attribute(self, node) return self:identifier(node.qualifier) .. "." .. self:identifier(node.name) end
function HANDLERS.parameter(self, node) return self:placeholder(self._numbers[node]) end
function HANDLERS.constant(self, node) return self:literal(node.value) end
function HANDLERS.null() return "NULL" end
function HANDLERS.default() return "DEFAULT" end
function HANDLERS.comparison(self, node)
  return self:operand(node.left, 4) .. " " .. COMPARISON[node.operator] .. " " .. self:operand(node.right, 4)
end
function HANDLERS.arithmetic(self, node)
  local level = precedence(node)
  return self:operand(node.left, level) .. " " .. ARITHMETIC[node.operator] .. " " .. self:operand(node.right, level)
end
function HANDLERS.is_null(self, node)
  return self:operand(node.operand, 4) .. (node.negated and " IS NOT NULL" or " IS NULL")
end
function HANDLERS.between(self, node)
  return self:operand(node.operand, 4) .. " BETWEEN " .. self:operand(node.low, 4) .. " AND " .. self:operand(node.high, 4)
end
function HANDLERS.in_list(self, node)
  return self:operand(node.operand, 4) .. " IN (" .. self:join_list(node.items, plain, ", ") .. ")"
end
function HANDLERS.like(self, node)
  local text = self:operand(node.operand, 4) .. " LIKE " .. self:operand(node.pattern, 4)
  if node.escape ~= nil then
    -- one validated printable ASCII character, escaped like any literal
    if type(node.escape) ~= "string" or #node.escape ~= 1 or node.escape:find("[%c\128-\255]") then
      refuse(self, "invalid_text", "the escape of like is one printable ASCII character")
    end
    text = text .. " ESCAPE " .. self:string_literal(node.escape)
  end
  return text
end
function HANDLERS.conjunction(self, node)
  local parts = {}
  for index, operand in ipairs(node.operands) do parts[index] = self:operand(operand, 2) end
  return table.concat(parts, " AND ")
end
function HANDLERS.disjunction(self, node)
  local parts = {}
  for index, operand in ipairs(node.operands) do parts[index] = self:operand(operand, 1) end
  return table.concat(parts, " OR ")
end
function HANDLERS.negation(self, node) return "NOT (" .. self:expression(node.operand) .. ")" end
function HANDLERS.raw(self, node)
  local index, count = 0, #node.parameters
  local text = node.text:gsub("%?%??", function(found)
    if found == "??" then return "?" end
    index = index + 1
    local parameter = node.parameters[index]
    if parameter == nil then
      refuse(self, "placeholder_mismatch", "a raw fragment has more placeholders than parameters")
    end
    return self:placeholder(self._numbers[parameter])
  end)
  if index ~= count then refuse(self, "placeholder_mismatch", "a raw fragment has fewer placeholders than parameters") end
  return text
end
function HANDLERS.order_key(self, node)
  local text = self:expression(node.operand) .. (node.direction == "descending" and " DESC" or " ASC")
  if node.nulls ~= nil then text = text .. (node.nulls == "first" and " NULLS FIRST" or " NULLS LAST") end
  return text
end
function HANDLERS.rename(self, node)
  refuse(self, "misplaced_rename", "a rename (AS) is only an item of a projection or of returning")
  return ""
end
function HANDLERS.aggregate(self, node)
  local name = AGGREGATE[node.operator]
  if node.operand == nil then return name .. "(*)" end
  return name .. "(" .. (node.operator == "count_distinct" and "DISTINCT " or "") .. self:expression(node.operand) .. ")"
end
function HANDLERS.scalar_query(self, node) return "(" .. self:select(node.query) .. ")" end
function HANDLERS.exists(self, node) return "EXISTS (" .. self:select(node.query) .. ")" end
function HANDLERS.in_query(self, node)
  return self:operand(node.operand, 4) .. " IN (" .. self:select(node.query) .. ")"
end
function HANDLERS.tuple(self, node) return "(" .. self:join_list(node.items, plain, ", ") .. ")" end

function HANDLERS.insert(self, node)
  local text = "INSERT INTO " .. self:relation_reference(node.relation, false) .. " ("
    .. self:identifier_list(node.attribute_names) .. ") "
  if node.tuples ~= nil then
    text = text .. "VALUES " .. self:join_list(node.tuples, plain, ", ")
  elseif node.query ~= nil then
    text = text .. self:select(node.query)
  else
    refuse(self, "incomplete_insert", "an insert without values() or from() is refused")
  end
  return text .. self:returning(node)
end
function HANDLERS.update(self, node)
  local assignments = {}
  for index, assignment in ipairs(node.assignments) do
    assignments[index] = self:identifier(assignment.name) .. " = " .. self:expression(assignment.value)
  end
  return "UPDATE " .. self:relation_reference(node.relation, true) .. " SET " .. table.concat(assignments, ", ")
    .. self:where_clause(node) .. self:returning(node)
end
HANDLERS["delete"] = function(self, node)
  return "DELETE FROM " .. self:relation_reference(node.relation, true) .. self:where_clause(node) .. self:returning(node)
end

function HANDLERS.create_relation(self, node)
  local parts = {}
  for _, attribute in ipairs(node.attributes) do parts[#parts + 1] = self:attribute_definition(attribute) end
  for _, constraint in ipairs(node.constraints) do parts[#parts + 1] = self:constraint(constraint) end
  return "CREATE TABLE " .. self:qualified(node.name, node.database_schema) .. " (" .. table.concat(parts, ", ") .. ")"
end
function HANDLERS.drop_relation(self, node)
  return "DROP TABLE " .. (node.if_exists and "IF EXISTS " or "") .. self:qualified(node.name, node.database_schema)
end
function HANDLERS.rename_relation(self, node)
  return "ALTER TABLE " .. self:qualified(node.name, node.database_schema) .. " RENAME TO " .. self:identifier(node.new_name)
end
function HANDLERS.alter_relation(self, node) return self:alter_relation(node) end
function HANDLERS.create_index(self, node)
  local keys = {}
  for index, key in ipairs(node.keys) do
    keys[index] = self:identifier(key.name) .. (key.direction == "descending" and " DESC" or "")
  end
  return "CREATE " .. (node.unique and "UNIQUE " or "") .. "INDEX " .. (node.if_not_exists and "IF NOT EXISTS " or "")
    .. self:identifier(node.name) .. " ON " .. self:qualified(node.relation_name, node.database_schema) .. " ("
    .. table.concat(keys, ", ") .. ")"
end
function HANDLERS.drop_index(self, node)
  return "DROP INDEX " .. (node.if_exists and "IF EXISTS " or "") .. self:qualified(node.name, node.database_schema)
end
function HANDLERS.raw_definition(self, node)
  if type(node.text) ~= "string" or node.text:find("%z") then refuse(self, "invalid_text", "a raw definition is text without NUL") end
  return node.text
end

---@param self hecate.sql.Translator
function Translator:init()
  local visitor = {}
  for kind, handler in pairs(HANDLERS) do
    visitor[kind] = function(_, node) return handler(self, node) end
  end
  self._visitor = visitor
  self._numbers, self._values = {}, {}
end

--- Translates a query, a data manipulation statement or a definition into the statements to send, in order: one for
--- everything but an `alter_relation`, which gives one per alteration. Raises `hecate.sql.TranslationError` for a tree
--- that the dialect cannot write (an update or a delete without `where` or `all_rows`, an insert without source, a
--- clause out of order, ...) and `hecate.core.ArgumentError` when `expression` is not a node.
---@param expression hecate.query.Node
---@return hecate.sql.Statement_[] statements
function Translator:translate(expression)
  if not query.Node or not core.is_instance_of(expression, query.Node) then
    error(core.ArgumentError("sql.Translator.translate: expected a node of a query expression tree"), 2)
  end
  self:number_parameters(expression)
  local result = expression:accept(self._visitor)
  local texts = type(result) == "string" and { result } or result
  local statements = {}
  for index, text in ipairs(texts) do
    local parameters = {}
    if index == 1 then
      for position = 1, #self._values do parameters[position] = self._values[position] end
    end
    statements[index] = { text = text, parameters = parameters }
  end
  return statements
end

return { Translator = core.finalise(Translator), refuse = refuse }
