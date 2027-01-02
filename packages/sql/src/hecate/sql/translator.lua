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
global <const> require, type, ipairs, pairs, error, table, tostring, tonumber, math

local core = require("hecate.core")
local query = require("hecate.query")
local errors = require("hecate.sql.errors")
local types = require("hecate.sql.types")

--- The limits of the types of a database, `nil` for a limit that the dialect does not enforce (SQLite). The translator refuses a
--- type beyond them (`TranslationError` `type_limit`) instead of sending a definition that the server would refuse or, worse,
--- change silently.
---@class hecate.sql.TypeLimits
---@field decimal_precision? integer  the most significant digits of `decimal`
---@field decimal_scale? integer  the most digits after the point (also at most the precision)
---@field varchar_length? integer  the most characters of `varchar`

--- One statement ready for a driver.
---@class hecate.sql.TranslatedStatement
---@field text string  SQL with the placeholders of the dialect
---@field parameters any[]  the bound values: by placeholder number, or in the order of the placeholders in the text when the dialect's placeholders are positional (`?`)

--- A translator for one dialect. Use `translate`; a dialect subclasses it and overrides the hooks.
---@class hecate.sql.Translator
---@field name string  the dialect name (`postgresql`)
---@field positional boolean  the placeholders carry no number (`?`): the parameters are bound in the order of the text
---@field native_nulls_ordering boolean  the dialect writes `NULLS FIRST`/`NULLS LAST`; otherwise it is emulated
---@field index_if_exists boolean  the dialect writes `DROP INDEX IF EXISTS`
---@field arrays boolean  the database has arrays (PostgreSQL only)
---@field descriptor table  what the driver reports: `{ dialect, version, capabilities }`
---@field transactional_ddl boolean  a schema change can be rolled back with its transaction (PostgreSQL, SQLite and SQL Server); MySQL and MariaDB commit at each definition statement
---@field limits hecate.sql.TypeLimits  the type limits that the database enforces
local Translator = core.class("Translator")
Translator.transactional_ddl = true
Translator.limits = {}
Translator.positional = false
Translator.native_nulls_ordering = true
Translator.index_if_exists = true
Translator.arrays = false

local JOINS <const> = { inner = "INNER JOIN", left = "LEFT JOIN", right = "RIGHT JOIN", full = "FULL JOIN", cross = "CROSS JOIN" }
local SET_OPERATORS <const> = { union = "UNION", intersection = "INTERSECT", difference = "EXCEPT" }
local ACTIONS <const> = {
  no_action = "NO ACTION", restrict = "RESTRICT", cascade = "CASCADE", set_null = "SET NULL", set_default = "SET DEFAULT",
}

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
--- Complexity: time O(1), space O(1)
---@param name string
---@return string
function Translator:quote_identifier(name) refuse(self, "unsupported_dialect", "quote_identifier is not implemented") return name end

--- The placeholder of the parameter number `index`. A dialect implements it.
--- Complexity: time O(1), space O(1)
---@param index integer
---@return string
function Translator:placeholder(index) refuse(self, "unsupported_dialect", "placeholder is not implemented") return "" end

--- A string written inline and escaped (definitions only). A dialect implements it.
--- Complexity: time O(1), space O(1)
---@param value string
---@return string
function Translator:string_literal(value) refuse(self, "unsupported_dialect", "string_literal is not implemented") return value end

--- A boolean written inline.
--- Complexity: time O(1), space O(1)
---@param value boolean
---@return string
function Translator:boolean_literal(value) return value and "TRUE" or "FALSE" end

--- The name of a portable data type (a `hecate.query` type node) in the dialect. A dialect implements it.
--- Complexity: time O(1), space O(1)
---@param node any
---@return string
function Translator:type_name(node) refuse(self, "unsupported_dialect", "type_name is not implemented", { kind = node.kind }) return "" end

--- `type_name` after the check of the limits of the database. Complexity O(1).
--- Complexity: time O(1), space O(1)
---@param node any
---@return string
function Translator:written_type(node)
  local limits = self.limits
  local kind = node.kind
  if kind == "array_type" then
    if not self.arrays then
      refuse(self, "unsupported_feature", self.name .. " has no arrays: they exist only in PostgreSQL", { feature = "array" })
    end
    return self:written_type(node.element) .. "[]"
  end
  if kind == "decimal_type" then
    local maximum = limits.decimal_precision
    if maximum ~= nil and node.precision > maximum then
      refuse(self, "type_limit", ("%s holds at most %d digits in a decimal, got %d"):format(self.name, maximum, node.precision),
        { limit = "decimal_precision", maximum = maximum, value = node.precision })
    end
    maximum = limits.decimal_scale
    if maximum ~= nil and node.scale ~= nil and node.scale > maximum then
      refuse(self, "type_limit", ("%s holds at most %d digits after the point in a decimal, got %d"):format(self.name, maximum, node.scale),
        { limit = "decimal_scale", maximum = maximum, value = node.scale })
    end
  elseif kind == "varchar_type" then
    local maximum = limits.varchar_length
    if maximum ~= nil and node.length > maximum then
      refuse(self, "type_limit", ("%s holds at most %d characters in a varchar, got %d"):format(self.name, maximum, node.length),
        { limit = "varchar_length", maximum = maximum, value = node.length })
    end
  end
  return self:type_name(node)
end

--- Checks a value to bind that is not a Lua primitive, and returns it: an array is refused where the database has none, and
--- a timestamp of a tree is in UTC (offset 0), because not every database keeps an offset and none may drop it silently.
--- Complexity: time O(n), space O(1)
--- n number of elements of an array, 1 otherwise
---@param value any
---@return any
function Translator:bound_value(value)
  if type(value) ~= "table" then return value end
  if core.is_instance_of(value, types.Array) then
    if not self.arrays then
      refuse(self, "unsupported_feature", self.name .. " has no arrays: they exist only in PostgreSQL", { feature = "array" })
    end
    for index = 1, #value do self:bound_value(value[index]) end
  elseif core.is_instance_of(value, types.Timestamp) and value.offset ~= 0 then
    refuse(self, "unsupported_value", "a timestamp to bind must be in UTC (offset 0): convert it first")
  end
  return value
end

--- What the dialect reports about itself (merged into the descriptor of a driver by `hecate.sql.dialect.describe`): whether a
--- schema change is transactional and the type limits.
--- Complexity: time O(1), space O(1)
---@return { transactional_ddl: boolean, type_limits: hecate.sql.TypeLimits }
function Translator:capabilities()
  local limits = {}
  for key, value in pairs(self.limits) do limits[key] = value end
  return { transactional_ddl = self.transactional_ddl, type_limits = limits }
end

--- The words after the type of an identity attribute. A dialect implements it.
--- Complexity: time O(1), space O(1)
---@return string
function Translator:identity_clause() refuse(self, "unsupported_dialect", "identity_clause is not implemented") return "" end

--- The keyword of a join. A dialect refuses a join it lacks (`unsupported_feature`).
--- Complexity: time O(1), space O(1)
---@param join_type string
---@return string
function Translator:join_keyword(join_type)
  if not self:supports_feature("join", join_type) then
    refuse(self, "unsupported_feature", ("%s has no %s JOIN"):format(self.name, join_type:upper()), { feature = join_type .. "_join" })
  end
  return JOINS[join_type]
end

--- The text of a set operator (`UNION ALL`); a dialect refuses a combination it lacks (`unsupported_feature`).
--- Complexity: time O(1), space O(1)
---@param node any  a `union`, `intersection` or `difference`
---@return string
function Translator:set_operator(node)
  if node.all and not self:supports_feature(node.kind, "all") then
    refuse(self, "unsupported_feature", ("%s has no ALL on %s"):format(self.name, SET_OPERATORS[node.kind]), { feature = "set_all" })
  end
  return SET_OPERATORS[node.kind] .. (node.all and " ALL" or "")
end

--- The `LIMIT`/`OFFSET` text (with a leading space), or `""`. `limit` and `offset` are counts or nil.
--- Complexity: time O(1), space O(1)
---@param limit any
---@param offset any
---@param ordered boolean  the query has an `ORDER BY`
---@param is_set boolean  the query is a set operation
---@return string
function Translator:paging(limit, offset, ordered, is_set)
  local tail = ""
  if limit ~= nil then tail = tail .. " LIMIT " .. self:count(limit) end
  if offset ~= nil then tail = tail .. " OFFSET " .. self:count(offset) end
  return tail
end

--- The text of the `DEFAULT` keyword of a `VALUES` tuple.
--- Complexity: time O(1), space O(1)
---@return string
function Translator:default_keyword()
  if not self:supports_feature("insert", "default") then
    refuse(self, "unsupported_feature", self.name .. " has no DEFAULT in VALUES", { feature = "default_values" })
  end
  return "DEFAULT"
end

--- `RECURSIVE` or not after `WITH`.
--- Complexity: time O(1), space O(1)
---@param recursive boolean
---@return string
function Translator:with_keyword(recursive) return recursive and "WITH RECURSIVE " or "WITH " end

--- The text of a referential action; a dialect refuses an action it lacks (`unsupported_feature`).
--- Complexity: time O(1), space O(1)
---@param action string
---@return string
function Translator:referential_action(action) return ACTIONS[action] end

--- Whether the statement `kind` (`insert`, `update`, `delete`) can carry `RETURNING` on the server the driver reported
--- (`descriptor.version`, `descriptor.capabilities.returning`). A dialect that writes `RETURNING` and has it from a
--- version on overrides it; the default is yes.
--- Complexity: time O(1), space O(1)
---@param kind string
---@return boolean
function Translator:allows_returning(kind) return true end

--- Whether the dialect, on the server that the driver reported, writes the optional feature of a node kind (the names of
--- `query.features`: a `full` join, the `all` of an `intersection`, a `returning` of an `insert`, ...). It is the one rule
--- that both `SqlEvaluator:supports(kind, feature)` and the translation consult, so that they cannot disagree: the
--- refusals of `translate` (`unsupported_feature`, `unsupported_capability`) are made exactly where it answers `false`.
--- A dialect overrides it, calling this one for the rest. Complexity O(1).
--- Complexity: time O(1), space O(1)
---@param kind string
---@param feature string
---@return boolean
function Translator:supports_feature(kind, feature)
  if feature == "returning" then return self:allows_returning(kind) end
  if kind == "drop_index" and feature == "if_exists" then return self.index_if_exists end
  return true
end

--- The `OUTPUT` clause of a statement (without spaces around), or `""`; only the dialects that have `OUTPUT` instead of
--- `RETURNING` write one.
--- Complexity: time O(1), space O(1)
---@param node any
---@return string
function Translator:output_clause(node) return "" end

-- Helpers --------------------------------------------------------------------------------------------------------------

--- The numbers of a version text (`"10.5.8-MariaDB"` is 10, 5, 8; the `5.5.5-` that MariaDB puts before its version
--- for replication is dropped). Anything unreadable is 0.0.0.
---@param text any
---@return integer major
---@return integer minor
---@return integer patch
local function parse_version(text)
  if type(text) ~= "string" then return 0, 0, 0 end
  local stripped = text:gsub("^5%.5%.5%-", "")
  local major, minor, patch = stripped:match("^v?(%d+)%.?(%d*)%.?(%d*)")
  return math.tointeger(tonumber(major)) or 0, math.tointeger(tonumber(minor)) or 0, math.tointeger(tonumber(patch)) or 0
end

--- Whether the version that the driver reported is at least `major.minor.patch`. An unknown version is not.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@param major integer
---@param minor? integer
---@param patch? integer
---@return boolean
function Translator:version_at_least(major, minor, patch)
  local a, b, c = parse_version(self.descriptor.version)
  minor, patch = minor or 0, patch or 0
  if a ~= major then return a > major end
  if b ~= minor then return b > minor end
  return c >= patch
end

--- What the driver reported about `returning`: `true`, `false`, or `nil` when it did not say.
--- Complexity: time O(1), space O(1)
---@return boolean|nil
function Translator:reported_returning()
  local capabilities = self.descriptor.capabilities
  if type(capabilities) == "table" and type(capabilities.returning) == "boolean" then return capabilities.returning end
  return nil
end

--- Quotes `name`, refusing a NUL (the builders already refuse it; a node built directly is not validated).
--- Complexity: time O(n), space O(n)
--- n length of the name
---@param name any
---@return string
function Translator:identifier(name)
  if type(name) ~= "string" or name == "" or name:find("%z") then
    refuse(self, "invalid_text", "an identifier must be a non-empty string without NUL")
  end
  return self:quote_identifier(name)
end

--- Complexity: time O(n), space O(n)
--- n total length of the names
---@param names any  a `NodeList` of strings
---@return string
function Translator:identifier_list(names)
  local parts = {}
  for index, name in ipairs(names) do parts[index] = self:identifier(name) end
  return table.concat(parts, ", ")
end

--- `"schema"."name"`, or `"name"`.
--- Complexity: time O(n), space O(n)
--- n total length of the names
---@param name string
---@param database_schema? string
---@return string
function Translator:qualified(name, database_schema)
  if database_schema ~= nil then return self:identifier(database_schema) .. "." .. self:identifier(name) end
  return self:identifier(name)
end

--- A literal of a definition, written inline and escaped (the one place a value becomes text).
--- Complexity: time O(n), space O(n)
--- n length of the value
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
--- Complexity: time O(1), space O(1)
---@param count any
---@return string
function Translator:count(count)
  local integer = math.tointeger(count)
  if integer == nil or integer < 0 then refuse(self, "invalid_text", "a limit or an offset is a non-negative integer") end
  return ("%d"):format(integer)
end

--- Numbers the parameters of `root` in a depth-first, left-to-right walk (a stack; a node reached twice is walked once).
--- Complexity: time O(n), space O(n)
--- n number of nodes of the tree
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
        values[#values + 1] = self:bound_value(current.value)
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
  self._numbers, self._values, self._bound = numbers, values, {}
end

--- The placeholder of a parameter node. With positional placeholders the value is also appended to the values bound in
--- the order of the text, so a node written twice is bound twice.
--- Complexity: time O(1) amortised, space O(1)
---@param node any  a `parameter`
---@return string
function Translator:parameter_placeholder(node)
  local index = self._numbers[node]
  if self.positional then self._bound[#self._bound + 1] = self._values[index] end
  return self:placeholder(index)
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
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function Translator:expression(node) return node:accept(self._visitor) end

--- The text of `node` as an operand of an operator of precedence `parent`, parenthesised when it binds no tighter.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@param parent integer
---@return string
function Translator:operand(node, parent)
  local text = node:accept(self._visitor)
  if precedence(node) <= parent then return "(" .. text .. ")" end
  return text
end

--- An item of a projection or of `RETURNING`: an expression, or `expression AS name` for a `rename`.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function Translator:item(node)
  if node.kind == "rename" then
    return self:expression(node.operand) .. " AS " .. self:identifier(node.name)
  end
  return self:expression(node)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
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

--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any  a `relation`
---@param with_alias boolean
---@return string
function Translator:relation_reference(node, with_alias)
  local text = self:qualified(node.name, node.database_schema)
  if with_alias and node.alias ~= nil then text = text .. " AS " .. self:identifier(node.alias) end
  return text
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a relation, a join or a derived table (a `renamed_query` node)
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
  refuse(self, "unsupported_shape", "a source of FROM is a relation, a join or a derived table (a `renamed_query` node), got " .. kind,
    { kind = kind })
  return ""
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a `join`
---@return string
function Translator:join(node)
  local text = self:source(node.left, false) .. " " .. self:join_keyword(node.join_type) .. " " .. self:source(node.right, true)
  if node.join_type ~= "cross" then text = text .. " ON " .. self:expression(node.on) end
  return text
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a `union`, `intersection` or `difference`
---@return string
function Translator:set_operation(node)
  return "(" .. self:select(node.left) .. ") " .. self:set_operator(node) .. " (" .. self:select(node.right) .. ")"
end

--- The layers of a query chain, outermost first, and the node under them (a relation, a join, a derived table, a set
--- operation or a `with`).
--- Complexity: time O(d), space O(d)
--- d depth of the tree
---@param node any
---@return any[] layers
---@return any base
function Translator:layers(node)
  local layers, base = {}, node
  while STAGE[base.kind] ~= nil do
    layers[#layers + 1] = base
    base = base.input
  end
  return layers, base
end

--- The text of a query. The layers of the chain (`selection`, `grouping`, `having`, `projection`, `distinct`, `ordering`,
--- `offset`, `limit`) become the clauses of one `SELECT` while they come in the order of the clauses of SQL
--- (WHERE, GROUP BY, HAVING, SELECT, DISTINCT, ORDER BY, OFFSET, LIMIT); two selections (or two havings) are joined with AND,
--- an outer ordering replaces an inner one. A layer out of that order would need a derived table with an alias the tree does
--- not give, so it is refused (`unsupported_shape`): `rename` the inner query.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a query
---@return string
function Translator:select(node)
  local layers, base = self:layers(node)
  local is_set = SET_OPERATORS[base.kind] ~= nil
  local stage, wheres, havings, grouping, projection, distinct, ordering, offset, limit = 0, {}, {}, nil, nil, false, nil, nil, nil
  for index = #layers, 1, -1 do
    local layer = layers[index]
    local kind, rank = layer.kind, STAGE[layer.kind]
    if base.kind == "with" or (is_set and rank < 7) then
      refuse(self, "unsupported_shape", ("a %s over a %s: make it a derived table first: query.relation(query, { alias = ... })"):format(kind, base.kind), { kind = kind })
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
        ("a %s after a clause that comes later in SQL: make the inner query a derived table: query.relation(query, { alias = ... })"):format(kind),
        { kind = kind })
    end
  end

  local tail = self:paging(limit, offset, ordering ~= nil, is_set)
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
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param predicates any[]
---@return string
function Translator:conjunction_of(predicates)
  if #predicates == 1 then return self:expression(predicates[1]) end
  local parts = {}
  for index, predicate in ipairs(predicates) do parts[index] = self:operand(predicate, 2) end
  return table.concat(parts, " AND ")
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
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

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function Translator:returning(node)
  if node.returning_items == nil then return "" end
  if not self:supports_feature(node.kind, "returning") then
    refuse(self, "unsupported_capability",
      ("%s: RETURNING on %s is not available on this server (version %s); read the generated values with a query"):format(
        self.name, node.kind, tostring(self.descriptor.version)), { kind = node.kind, capability = "returning" })
  end
  return " RETURNING " .. self:join_list(node.returning_items, Translator.item, ", ")
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function Translator:where_clause(node)
  -- `translate` called `statement:check()`: without predicate, the statement is `unrestricted()`.
  if node.predicate ~= nil then return " WHERE " .. self:expression(node.predicate) end
  return ""
end

-- Definitions ----------------------------------------------------------------------------------------------------------

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a `constant`, `null` or `raw` default
---@param type? any  the data type node of the attribute, when known
---@return string
function Translator:default_value(node, type)
  if node.kind == "raw" then return "(" .. self:expression(node) .. ")" end
  return self:expression(node)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  an `attribute_definition`
---@return string
function Translator:attribute_definition(node)
  local text = self:identifier(node.name) .. " " .. self:written_type(node.type)
  if node.identity then text = text .. " " .. self:identity_clause() end
  if node.not_null then text = text .. " NOT NULL" end
  if node.default ~= nil then text = text .. " DEFAULT " .. self:default_value(node.default, node.type) end
  return text
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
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
      .. self:identifier_list(node.referenced_attribute_names) .. ") ON DELETE " .. self:referential_action(node.on_delete)
      .. " ON UPDATE " .. self:referential_action(node.on_update)
  elseif kind == "check" then
    return text .. "CHECK (" .. self:expression(node.predicate) .. ")"
  end
  refuse(self, "unsupported_shape", "unknown constraint " .. tostring(kind), { kind = kind })
  return ""
end

--- The statements of an `alter_relation`: one per alteration (a renamed attribute cannot share a statement).
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string[]
function Translator:alter_relation(node)
  local statements = {}
  for _, alteration in ipairs(node.alterations) do statements[#statements + 1] = self:alteration(node, alteration) end
  return statements
end

--- The statement of one alteration of an `alter_relation`. A dialect overrides it for the alterations it writes
--- differently or refuses.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any  the `alter_relation`
---@param alteration any
---@return string
function Translator:alteration(node, alteration)
  local prefix = "ALTER TABLE " .. self:qualified(node.name, node.database_schema) .. " "
  local kind = alteration.kind
  if kind == "add_attribute" then
    return prefix .. "ADD COLUMN " .. self:attribute_definition(alteration.attribute)
  elseif kind == "drop_attribute" then
    return prefix .. "DROP COLUMN " .. self:identifier(alteration.name)
  elseif kind == "rename_attribute" then
    return prefix .. "RENAME COLUMN " .. self:identifier(alteration.name) .. " TO " .. self:identifier(alteration.new_name)
  elseif kind == "alter_attribute" then
    local column, actions = "ALTER COLUMN " .. self:identifier(alteration.name) .. " ", {}
    if alteration.type ~= nil then actions[#actions + 1] = column .. "TYPE " .. self:written_type(alteration.type) end
    if alteration.not_null ~= nil then
      actions[#actions + 1] = column .. (alteration.not_null and "SET NOT NULL" or "DROP NOT NULL")
    end
    if alteration.default ~= nil then
      actions[#actions + 1] = column .. "SET DEFAULT " .. self:default_value(alteration.default, alteration.type)
    elseif alteration.drop_default then
      actions[#actions + 1] = column .. "DROP DEFAULT"
    end
    return prefix .. table.concat(actions, ", ")
  elseif kind == "add_constraint" then
    -- ISO/IEC 9075-2, 11.4: <add table constraint definition> and <drop table constraint definition>
    return prefix .. "ADD " .. self:constraint(alteration.constraint)
  elseif kind == "drop_constraint" then
    return prefix .. "DROP CONSTRAINT " .. self:identifier(alteration.name)
  end
  refuse(self, "unsupported_shape", "unknown alteration " .. tostring(kind), { kind = kind })
  return ""
end

--- Complexity: time O(n), space O(n)
--- n length of the name
---@param node any  an `attribute`
---@return string
function Translator:attribute_reference(node) return self:identifier(node.qualifier) .. "." .. self:identifier(node.name) end

--- An item of `ORDER BY`. A dialect without `NULLS FIRST`/`NULLS LAST` (`native_nulls_ordering` false, `NULL` sorting as the
--- lowest value) writes the same order with a leading `CASE` key.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  an `order_key`
---@return string
function Translator:order_key(node)
  local descending = node.direction == "descending"
  local suffix = descending and " DESC" or " ASC"
  if node.nulls == nil then return self:expression(node.operand) .. suffix end
  if self.native_nulls_ordering then
    return self:expression(node.operand) .. suffix .. (node.nulls == "first" and " NULLS FIRST" or " NULLS LAST")
  end
  if (node.nulls == "first") == not descending then return self:expression(node.operand) .. suffix end
  local rank = node.nulls == "first" and "0 ELSE 1" or "1 ELSE 0"
  local lead = "CASE WHEN " .. self:operand(node.operand, 4) .. " IS NULL THEN " .. rank .. " END ASC, "
  return lead .. self:expression(node.operand) .. suffix
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  an `insert`
---@return string
function Translator:insert(node)
  local text = "INSERT INTO " .. self:relation_reference(node.relation, false) .. " ("
    .. self:identifier_list(node.attribute_names) .. ") "
  local output = self:output_clause(node)
  if output ~= "" then text = text .. output .. " " end
  if node.tuples ~= nil then
    text = text .. "VALUES " .. self:join_list(node.tuples, plain, ", ")
  else
    text = text .. self:select(node.query)
  end
  return text .. self:returning(node)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  an `update`
---@return string
function Translator:update(node)
  local assignments = {}
  for index, assignment in ipairs(node.assignments) do
    assignments[index] = self:identifier(assignment.name) .. " = " .. self:expression(assignment.value)
  end
  local text = "UPDATE " .. self:relation_reference(node.relation, true) .. " SET " .. table.concat(assignments, ", ")
  local output = self:output_clause(node)
  if output ~= "" then text = text .. " " .. output end
  return text .. self:where_clause(node) .. self:returning(node)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a `delete`
---@return string
function Translator:delete(node)
  local text = "DELETE FROM " .. self:relation_reference(node.relation, true)
  local output = self:output_clause(node)
  if output ~= "" then text = text .. " " .. output end
  return text .. self:where_clause(node) .. self:returning(node)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a `create_relation`
---@return string
function Translator:create_relation(node)
  local parts = {}
  for _, attribute in ipairs(node.attributes) do parts[#parts + 1] = self:attribute_definition(attribute) end
  for _, constraint in ipairs(node.constraints) do parts[#parts + 1] = self:constraint(constraint) end
  return "CREATE TABLE " .. self:qualified(node.name, node.database_schema) .. " (" .. table.concat(parts, ", ") .. ")"
end

--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any  a `drop_relation`
---@return string
function Translator:drop_relation(node)
  return "DROP TABLE " .. (node.if_exists and "IF EXISTS " or "") .. self:qualified(node.name, node.database_schema)
end

--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any  a `rename_relation`
---@return string
function Translator:rename_relation(node)
  return "ALTER TABLE " .. self:qualified(node.name, node.database_schema) .. " RENAME TO " .. self:identifier(node.new_name)
end

--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any  a `create_index`
---@return string
function Translator:create_index(node)
  local keys = {}
  for index, key in ipairs(node.keys) do
    keys[index] = self:identifier(key.name) .. (key.direction == "descending" and " DESC" or "")
  end
  return "CREATE " .. (node.unique and "UNIQUE " or "") .. "INDEX "
    .. self:identifier(node.name) .. " ON " .. self:qualified(node.relation_name, node.database_schema) .. " ("
    .. table.concat(keys, ", ") .. ")"
end

--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any  a `drop_index`
---@return string
function Translator:drop_index(node)
  if node.if_exists and not self:supports_feature("drop_index", "if_exists") then
    refuse(self, "unsupported_feature", self.name .. " has no DROP INDEX IF EXISTS", { feature = "index_if_exists" })
  end
  return "DROP INDEX " .. (node.if_exists and "IF EXISTS " or "") .. self:qualified(node.name, node.database_schema)
end

-- The visitor ----------------------------------------------------------------------------------------------------------

local HANDLERS <const> = {}

for kind in pairs(STAGE) do HANDLERS[kind] = Translator.select end
for kind in pairs(SET_OPERATORS) do HANDLERS[kind] = Translator.select end
HANDLERS.renamed_query = function(self, node) return "(" .. self:select(node.input) .. ") AS " .. self:identifier(node.alias) end
HANDLERS.with = Translator.select
HANDLERS.relation = Translator.select
HANDLERS.join = Translator.select

function HANDLERS.attribute(self, node) return self:attribute_reference(node) end
function HANDLERS.parameter(self, node) return self:parameter_placeholder(node) end
function HANDLERS.constant(self, node) return self:literal(node.value) end
function HANDLERS.null() return "NULL" end
function HANDLERS.default(self) return self:default_keyword() end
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
    return self:parameter_placeholder(parameter)
  end)
  if index ~= count then refuse(self, "placeholder_mismatch", "a raw fragment has fewer placeholders than parameters") end
  return text
end
function HANDLERS.order_key(self, node) return self:order_key(node) end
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

function HANDLERS.insert(self, node) return self:insert(node) end
function HANDLERS.update(self, node) return self:update(node) end
HANDLERS["delete"] = function(self, node) return self:delete(node) end
function HANDLERS.create_relation(self, node) return self:create_relation(node) end
function HANDLERS.drop_relation(self, node) return self:drop_relation(node) end
function HANDLERS.rename_relation(self, node) return self:rename_relation(node) end
function HANDLERS.alter_relation(self, node) return self:alter_relation(node) end
function HANDLERS.create_index(self, node) return self:create_index(node) end
function HANDLERS.drop_index(self, node) return self:drop_index(node) end
function HANDLERS.raw_definition(self, node)
  if type(node.text) ~= "string" or node.text:find("%z") then refuse(self, "invalid_text", "a raw definition is text without NUL") end
  return node.text
end

--- The node kinds that have no handler: the statement that holds one writes it itself.
local PARTS <const> = {
  attribute_definition = true, primary_key = true, unique = true, foreign_key = true, check = true, index_key = true,
  add_attribute = true, drop_attribute = true, rename_attribute = true, alter_attribute = true, add_constraint = true,
  drop_constraint = true, assignment = true, common_table = true, integer_type = true, decimal_type = true, varchar_type = true, timestamp_type = true,
  array_type = true, text_type = true, boolean_type = true, binary_type = true, date_type = true, time_type = true,
  uuid_type = true, json_type = true,
}

--- Whether the dialect writes the node kind, in whole or in part: the rule of `SqlEvaluator:supports(kind)`. A kind that it
--- refuses wherever it stands answers `false`; a dialect overrides this, calling this one for the rest.
--- Complexity: time O(1), space O(1)
---@param kind string
---@return boolean
function Translator:writes(kind)
  if kind == "array_type" then return self.arrays end
  return HANDLERS[kind] ~= nil or PARTS[kind] == true
end

--- `descriptor` is what the driver reports (`{ dialect, version, capabilities }`); a dialect reads the version and the
--- capabilities from it (`returning`).
--- Complexity: time O(1), space O(1)
---@param self hecate.sql.Translator
---@param descriptor? table
function Translator:init(descriptor)
  self.descriptor = type(descriptor) == "table" and descriptor or {}
  local visitor = {}
  for kind, handler in pairs(HANDLERS) do
    visitor[kind] = function(_, node) return handler(self, node) end
  end
  self._visitor = visitor
  self._numbers, self._values = {}, {}
end

--- Translates a query, a data manipulation statement or a definition into the statements to send, in order: one for
--- everything but an `alter_relation`, which gives one per alteration. Raises `hecate.sql.TranslationError` for a tree
--- that the dialect cannot write (a clause out of order, a feature the dialect lacks, ...), `hecate.query.InvalidExpressionError`
--- (`incomplete_statement`, from `statement:check()`, which it calls first) for an update or a delete without `where` or
--- `unrestricted`, or an insert without source, and `hecate.core.ArgumentError` when `expression` is not a node.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param expression hecate.query.Node
---@return hecate.sql.TranslatedStatement[] statements
function Translator:translate(expression)
  if not query.Node or not core.is_instance_of(expression, query.Node) then
    error(core.ArgumentError("sql.Translator.translate: expected a node of a query expression tree"), 2)
  end
  if expression.is_statement then (expression --[[@as hecate.query.Statement]]):check() end
  self:number_parameters(expression)
  local result = expression:accept(self._visitor)
  local texts = type(result) == "string" and { result } or result
  local statements = {}
  for index, text in ipairs(texts) do
    local parameters = {}
    if index == 1 then
      local values = self.positional and self._bound or self._values
      for position = 1, #values do parameters[position] = values[position] end
    end
    statements[index] = { text = text, parameters = parameters }
  end
  return statements
end

return { Translator = core.finalise(Translator), refuse = refuse }
