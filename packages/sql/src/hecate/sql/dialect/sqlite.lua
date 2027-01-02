-- The SQLite dialect (SQLite 3.30 and later; `RETURNING` from 3.35, `RIGHT`/`FULL JOIN` from 3.39): identifiers quoted with
-- `"` (doubled inside), numbered placeholders `?NNN`, strings with the quote doubled (a backslash is an ordinary
-- character), booleans as 1 and 0, `INTEGER PRIMARY KEY AUTOINCREMENT` for an identity attribute. SQLite has no native
-- boolean, date, uuid or json type: the declared type names keep the meaning for the type mapping, and the affinity of
-- each name (SQLite "Datatypes", 3.1) is the reason for the choice made below.
global <const> require, ipairs, tostring, table

local core = require("hecate.core")
local translator = require("hecate.sql.translator")

local Base <const> = translator.Translator
local refuse <const> = translator.refuse

--- Translates the expression tree to SQLite.
---@class hecate.sql.SqliteTranslator : hecate.sql.Translator
local Sqlite = core.class("SqliteTranslator", Base)
--- The dialect name, as reported by `driver:descriptor().dialect`.
Sqlite.name = "sqlite"
-- SQLite enforces no limit on a declared type: the names carry an affinity only, and `limits` is empty.

--- ISO/IEC 9075-2, 5.4 (delimited identifier): `"` delimits, `""` stands for one `"`.
--- Complexity: time O(n), space O(n)
--- n length of the name
---@param name string
---@return string
function Sqlite:quote_identifier(name) return '"' .. name:gsub('"', '""') .. '"' end

--- `?1`, `?2`, ...: the number is the one of the parameter, so a node used twice is one parameter.
--- Complexity: time O(1), space O(1)
---@param index integer
---@return string
function Sqlite:placeholder(index) return "?" .. ("%d"):format(index) end

--- ISO/IEC 9075-2, 5.3 (character string literal): the quote is doubled; the backslash is an ordinary character.
--- Complexity: time O(n), space O(n)
--- n length of the value
---@param value string
---@return string
function Sqlite:string_literal(value) return "'" .. value:gsub("'", "''") .. "'" end

--- No `TRUE` and `FALSE` before 3.23: 1 and 0.
--- Complexity: time O(1), space O(1)
---@param value boolean
---@return string
function Sqlite:boolean_literal(value) return value and "1" or "0" end

-- Declared type names. A name that contains INT has the INTEGER affinity, CHAR/CLOB/TEXT the TEXT one, BLOB the BLOB one;
-- any other (BOOLEAN, DATE, ...) the NUMERIC one, which keeps a date or a timestamp text as text and 0/1 as integers.
-- A uuid is CHAR(36) and a json text is TEXT so that a value that looks like a number is never converted.
local TYPES <const> = {
  text_type = "TEXT", boolean_type = "BOOLEAN", binary_type = "BLOB", date_type = "DATE", time_type = "TIME",
  uuid_type = "CHAR(36)", json_type = "TEXT",
}
local INTEGERS <const> = { small = "SMALLINT", normal = "INTEGER", big = "BIGINT" }

--- Complexity: time O(1), space O(1)
---@param node any  a data type node
---@return string
function Sqlite:type_name(node)
  local kind = node.kind
  if TYPES[kind] then return TYPES[kind] end
  if kind == "integer_type" then return INTEGERS[node.size] end
  if kind == "decimal_type" then
    if node.scale ~= nil then return ("NUMERIC(%d, %d)"):format(node.precision, node.scale) end
    return ("NUMERIC(%d)"):format(node.precision)
  end
  if kind == "varchar_type" then return ("VARCHAR(%d)"):format(node.length) end
  if kind == "timestamp_type" then return "TIMESTAMP" end
  refuse(self, "unsupported_shape", "no SQLite type for " .. tostring(kind), { kind = kind })
  return ""
end

--- Written by `create_relation` (an identity is the `INTEGER PRIMARY KEY AUTOINCREMENT` of its column), never here.
--- Complexity: time O(1), space O(1)
---@return string
function Sqlite:identity_clause()
  refuse(self, "unsupported_shape", "sqlite writes an identity attribute only in CREATE TABLE, as its primary key",
    { feature = "identity" })
  return ""
end

--- No `DEFAULT` in `VALUES`, no `INTERSECT ALL` and no `EXCEPT ALL`; `RIGHT JOIN` and `FULL JOIN` from 3.39 (an unknown
--- version is not enough); `RETURNING` as `allows_returning`.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@param kind string
---@param feature string
---@return boolean
function Sqlite:supports_feature(kind, feature)
  if kind == "insert" and feature == "default" then return false end
  if (kind == "intersection" or kind == "difference") and feature == "all" then return false end
  if kind == "join" and (feature == "right" or feature == "full") then return self:version_at_least(3, 39) end
  return Base.supports_feature(self, kind, feature)
end

--- No `ALTER COLUMN`, no `ADD`/`DROP CONSTRAINT` and no `DEFAULT` in `VALUES`: the kinds are refused wherever they stand.
--- Complexity: time O(1), space O(1)
---@param kind string
---@return boolean
function Sqlite:writes(kind)
  if kind == "alter_attribute" or kind == "default" or kind == "add_constraint" or kind == "drop_constraint" then return false end
  return Base.writes(self, kind)
end

--- `DEFAULT` in a `VALUES` tuple does not exist in SQLite.
--- Complexity: time O(1), space O(1)
---@return string
function Sqlite:default_keyword()
  refuse(self, "unsupported_feature", "sqlite has no DEFAULT in VALUES: leave the attribute out of the insert",
    { feature = "default_values" })
  return ""
end

--- `RETURNING` from SQLite 3.35 (`descriptor.version`; a driver that reports `capabilities.returning` as a boolean decides
--- instead). An unknown version is not enough.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@param kind string
---@return boolean
function Sqlite:allows_returning(kind)
  local reported = self:reported_returning()
  if reported ~= nil then return reported end
  return self:version_at_least(3, 35)
end

--- `RIGHT JOIN` and `FULL JOIN` from SQLite 3.39.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@param join_type string
---@return string
function Sqlite:join_keyword(join_type)
  if not self:supports_feature("join", join_type) then
    refuse(self, "unsupported_feature",
      ("sqlite has no %s JOIN before 3.39 (version %s)"):format(join_type:upper(), tostring(self.descriptor.version)),
      { feature = join_type .. "_join" })
  end
  return Base.join_keyword(self, join_type)
end

--- No `INTERSECT ALL` and no `EXCEPT ALL`.
--- Complexity: time O(1), space O(1)
---@param node any
---@return string
function Sqlite:set_operator(node)
  if node.all and not self:supports_feature(node.kind, "all") then
    refuse(self, "unsupported_feature", "sqlite has only UNION ALL, not INTERSECT ALL or EXCEPT ALL", { feature = "set_all" })
  end
  return Base.set_operator(self, node)
end

local SET_KINDS <const> = { union = true, intersection = true, difference = true }

--- A member of a compound select is a bare `SELECT`: SQLite takes no parentheses around it and no `ORDER BY` or `LIMIT`
--- inside it, and evaluates the operators from left to right, so only the left member may itself be a set operation.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param operand any
---@param left boolean
---@return string
function Sqlite:compound_member(operand, left)
  local layers, base = self:layers(operand)
  for _, layer in ipairs(layers) do
    if layer.kind == "ordering" or layer.kind == "offset" or layer.kind == "limit" then
      refuse(self, "unsupported_shape", "sqlite takes no ORDER BY, LIMIT or OFFSET inside a member of a set operation: make the member a derived table",
        { kind = layer.kind })
    end
  end
  if base.kind == "with" or (not left and SET_KINDS[base.kind]) then
    refuse(self, "unsupported_shape", "sqlite takes a bare SELECT as the right member of a set operation", { kind = base.kind })
  end
  return self:select(operand)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function Sqlite:set_operation(node)
  return self:compound_member(node.left, true) .. " " .. self:set_operator(node) .. " "
    .. self:compound_member(node.right, false)
end

--- An offset needs a limit: a negative limit means none (SQLite "SELECT", LIMIT clause).
--- Complexity: time O(1), space O(1)
---@param limit any
---@param offset any
---@param ordered boolean
---@param is_set boolean
---@return string
function Sqlite:paging(limit, offset, ordered, is_set)
  if limit == nil and offset ~= nil then return " LIMIT -1 OFFSET " .. self:count(offset) end
  return Base.paging(self, limit, offset, ordered, is_set)
end

--- The parent table of a foreign key cannot be qualified.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function Sqlite:constraint(node)
  if node.kind == "foreign_key" and node.referenced_database_schema ~= nil then
    refuse(self, "unsupported_feature", "sqlite cannot qualify the table that a foreign key refers to", { feature = "foreign_key_schema" })
  end
  return Base.constraint(self, node)
end

--- SQLite writes `AUTOINCREMENT` only after `INTEGER PRIMARY KEY` in the column itself: the identity attribute is written
--- so, its primary key constraint (which must be that attribute alone) is not repeated at the end, and the type is
--- `INTEGER` (a `BIGINT` would not be the rowid).
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  a `create_relation`
---@return string
function Sqlite:create_relation(node)
  local identity, primary_key
  for _, attribute in ipairs(node.attributes) do
    if attribute.identity then
      if identity ~= nil then refuse(self, "unsupported_shape", "sqlite allows one identity attribute per relation", { feature = "identity" }) end
      identity = attribute
    end
  end
  if identity ~= nil then
    for _, constraint in ipairs(node.constraints) do
      if constraint.kind == "primary_key" then primary_key = constraint end
    end
    if primary_key == nil or #primary_key.attribute_names ~= 1 or primary_key.attribute_names[1] ~= identity.name
      or identity.type.kind ~= "integer_type" then
      refuse(self, "unsupported_shape",
        "sqlite needs an identity attribute to be an integer and the primary key of the relation, alone", { feature = "identity" })
    end
  end
  local parts = {}
  for _, attribute in ipairs(node.attributes) do
    if attribute == identity then
      local text = self:identifier(attribute.name) .. " INTEGER "
      if primary_key.constraint_name ~= nil then text = text .. "CONSTRAINT " .. self:identifier(primary_key.constraint_name) .. " " end
      text = text .. "PRIMARY KEY AUTOINCREMENT"
      if attribute.not_null then text = text .. " NOT NULL" end
      if attribute.default ~= nil then text = text .. " DEFAULT " .. self:default_value(attribute.default, attribute.type) end
      parts[#parts + 1] = text
    else
      parts[#parts + 1] = self:attribute_definition(attribute)
    end
  end
  for _, constraint in ipairs(node.constraints) do
    if constraint ~= primary_key then parts[#parts + 1] = self:constraint(constraint) end
  end
  return "CREATE TABLE " .. self:qualified(node.name, node.database_schema) .. " (" .. table.concat(parts, ", ") .. ")"
end

--- No `ALTER COLUMN`, no `ADD`/`DROP CONSTRAINT`, and no identity attribute added after creation.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@param alteration any
---@return string
function Sqlite:alteration(node, alteration)
  if alteration.kind == "alter_attribute" then
    refuse(self, "unsupported_feature", "sqlite has no ALTER COLUMN: create the relation again, or use raw_definition",
      { feature = "alter_attribute" })
  end
  if alteration.kind == "add_constraint" or alteration.kind == "drop_constraint" then
    refuse(self, "unsupported_feature",
      "sqlite cannot add or drop a constraint of an existing relation: create the relation again with the constraints wanted, copy the tuples and rename it",
      { feature = alteration.kind })
  end
  if alteration.kind == "add_attribute" and alteration.attribute.identity then
    refuse(self, "unsupported_feature", "sqlite cannot add an identity attribute to an existing relation", { feature = "identity" })
  end
  return Base.alteration(self, node, alteration)
end

--- The schema qualifies the index, not the table: `CREATE INDEX schema.name ON table (...)`.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@return string
function Sqlite:create_index(node)
  local keys = {}
  for index, key in ipairs(node.keys) do
    keys[index] = self:identifier(key.name) .. (key.direction == "descending" and " DESC" or "")
  end
  return "CREATE " .. (node.unique and "UNIQUE " or "") .. "INDEX "
    .. self:qualified(node.name, node.database_schema) .. " ON " .. self:identifier(node.relation_name) .. " ("
    .. table.concat(keys, ", ") .. ")"
end

return { SqliteTranslator = core.finalise(Sqlite) }
