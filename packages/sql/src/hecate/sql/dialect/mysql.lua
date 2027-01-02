-- The MySQL dialect (MySQL 8.0 and later): identifiers quoted with backticks (doubled inside), positional placeholders `?`,
-- strings with the backslash escaped, `AUTO_INCREMENT`, no `RETURNING`, no `FULL JOIN`, no `NULLS FIRST`/`NULLS LAST`
-- (emulated). MySQL is not ISO/IEC 9075 in its quoting and escapes: those parts cite the MySQL reference manual instead.
global <const> require, tostring

local core = require("hecate.core")
local translator = require("hecate.sql.translator")

local Base <const> = translator.Translator
local refuse <const> = translator.refuse

--- Translates the expression tree to MySQL. MariaDB (`hecate.sql.dialect.mariadb`) refines it.
---@class hecate.sql.MySqlTranslator : hecate.sql.Translator
local MySql = core.class("MySqlTranslator", Base)
--- The dialect name, as reported by `driver:descriptor().dialect`.
MySql.name = "mysql"
--- `DECIMAL(M, D)`: M up to 65 and D up to 30; `VARCHAR` is bounded (the limit of `utf8mb4`, the charset the driver must set: a `latin1` column could hold more, which is refused conservatively) by the row size of 65,535 bytes, 16,383 characters in
--- `utf8mb4` (MySQL reference manual, "Fixed-Point Types" and "Limits on Table Column Count and Row Size").
MySql.limits = { decimal_precision = 65, decimal_scale = 30, varchar_length = 16383 }
--- MySQL commits implicitly at each definition statement: a schema change is not transactional.
MySql.transactional_ddl = false
--- Placeholders are positional (`?`): values are bound in the order of the placeholders in the text.
MySql.positional = true
--- There is no `NULLS FIRST`/`NULLS LAST`: the ordering of nulls is emulated.
MySql.native_nulls_ordering = false
--- There is no `DROP INDEX IF EXISTS`.
MySql.index_if_exists = false

--- MySQL reference manual, "Schema Object Names": a backtick delimits, two backticks stand for one. (Written with the
--- default `sql_mode`: `ANSI_QUOTES` would make `"` an identifier quote too, which this translator never writes.)
--- Complexity: time O(n), space O(n)
--- n length of the name
---@param name string
---@return string
function MySql:quote_identifier(name) return "`" .. name:gsub("`", "``") .. "`" end

--- Positional: the value is bound in the order of the placeholders in the text.
--- Complexity: time O(1), space O(1)
---@param index integer
---@return string
function MySql:placeholder(index) return "?" end

-- MySQL reference manual, "String Literals", special character escape sequences: the quote is doubled, the backslash is
-- `\\`; a line feed, a carriage return and Control-Z are written as escapes so the text stays one readable line. The
-- driver must not set `NO_BACKSLASH_ESCAPES` (see docs/open-questions.md).
local ESCAPES <const> = { ["\\"] = "\\\\", ["'"] = "''", ["\n"] = "\\n", ["\r"] = "\\r", ["\26"] = "\\Z" }

--- Complexity: time O(n), space O(n)
--- n length of the value
---@param value string
---@return string
function MySql:string_literal(value) return "'" .. value:gsub("[\\'\n\r\26]", ESCAPES) .. "'" end

local TYPES <const> = {
  text_type = "LONGTEXT", boolean_type = "BOOLEAN", binary_type = "LONGBLOB", date_type = "DATE", time_type = "TIME(6)",
  uuid_type = "CHAR(36)", json_type = "JSON",
}
local INTEGERS <const> = { small = "SMALLINT", normal = "INT", big = "BIGINT" }

--- The types whose default must be written as an expression, in parentheses (MySQL 8.0.13; MariaDB 10.2.1).
local EXPRESSION_DEFAULT <const> = { text_type = true, binary_type = true, json_type = true }

--- Complexity: time O(1), space O(1)
---@param node any  a data type node
---@return string
function MySql:type_name(node)
  local kind = node.kind
  if TYPES[kind] then return TYPES[kind] end
  if kind == "integer_type" then return INTEGERS[node.size] end
  if kind == "decimal_type" then
    if node.scale ~= nil then return ("DECIMAL(%d, %d)"):format(node.precision, node.scale) end
    return ("DECIMAL(%d)"):format(node.precision)
  end
  if kind == "varchar_type" then return ("VARCHAR(%d)"):format(node.length) end
  -- microseconds, as PostgreSQL does; a TIMESTAMP is stored in UTC and shown in the session time zone
  if kind == "timestamp_type" then return node.with_time_zone and "TIMESTAMP(6)" or "DATETIME(6)" end
  refuse(self, "unsupported_shape", "no " .. self.name .. " type for " .. tostring(kind), { kind = kind })
  return ""
end

--- Complexity: time O(1), space O(1)
---@return string
function MySql:identity_clause() return "AUTO_INCREMENT" end

--- Complexity: time O(n), space O(n)
--- n length of the value
---@param node any
---@param type? any
---@return string
function MySql:default_value(node, type)
  local text = Base.default_value(self, node, type)
  if node.kind == "constant" and type ~= nil and EXPRESSION_DEFAULT[type.kind] then return "(" .. text .. ")" end
  return text
end

--- MySQL has no `RETURNING`: read the generated key of an insert from the result (`last_insert_id`).
--- Complexity: time O(1), space O(1)
---@param kind string
---@return boolean
function MySql:allows_returning(kind) return false end

--- No `FULL JOIN` (combine a `LEFT JOIN` and a `RIGHT JOIN` with a union) and no change of the type or of the nullability of
--- an attribute (`alteration`).
--- Complexity: time O(1), space O(1)
---@param kind string
---@param feature string
---@return boolean
function MySql:supports_feature(kind, feature)
  if kind == "join" and feature == "full" then return false end
  if kind == "alter_attribute" then return false end
  return Base.supports_feature(self, kind, feature)
end

--- Complexity: time O(1), space O(1)
---@param join_type string
---@return string
function MySql:join_keyword(join_type)
  if not self:supports_feature("join", join_type) then
    refuse(self, "unsupported_feature", self.name .. " has no FULL JOIN: combine a LEFT JOIN and a RIGHT JOIN with a union",
      { feature = "full_join" })
  end
  return Base.join_keyword(self, join_type)
end

--- An offset needs a limit: the largest unsigned 64-bit integer stands for "no limit" (MySQL reference manual, "LIMIT").
--- Complexity: time O(1), space O(1)
---@param limit any
---@param offset any
---@param ordered boolean
---@param is_set boolean
---@return string
function MySql:paging(limit, offset, ordered, is_set)
  if limit == nil and offset ~= nil then return " LIMIT 18446744073709551615 OFFSET " .. self:count(offset) end
  return Base.paging(self, limit, offset, ordered, is_set)
end

--- Complexity: time O(1), space O(1)
---@param action string
---@return string
function MySql:referential_action(action)
  if action == "set_default" then
    refuse(self, "unsupported_feature", self.name .. " (InnoDB) rejects ON DELETE/UPDATE SET DEFAULT", { feature = "set_default" })
  end
  return Base.referential_action(self, action)
end

--- `ALTER COLUMN ... TYPE` and `SET NOT NULL` do not exist: `MODIFY COLUMN` restates the whole definition, which an
--- alteration does not carry, so a change of type or of nullability is refused; a default is changed with an expression.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@param alteration any
---@return string
function MySql:alteration(node, alteration)
  if alteration.kind ~= "alter_attribute" then return Base.alteration(self, node, alteration) end
  if (alteration.type ~= nil and not self:supports_feature("alter_attribute", "type"))
    or (alteration.not_null ~= nil and not self:supports_feature("alter_attribute", "not_null")) then
    refuse(self, "unsupported_feature",
      self.name .. " changes a type or a nullability with MODIFY COLUMN, which needs the whole definition: drop and add the attribute, or use raw_definition",
      { feature = "alter_attribute" })
  end
  local column = "ALTER TABLE " .. self:qualified(node.name, node.database_schema) .. " ALTER COLUMN "
    .. self:identifier(alteration.name) .. " "
  if alteration.default ~= nil then
    local value = self:default_value(alteration.default, nil)
    if alteration.default.kind ~= "raw" then value = "(" .. value .. ")" end
    return column .. "SET DEFAULT " .. value
  end
  return column .. "DROP DEFAULT"
end

--- `DROP INDEX name ON table`: the index is named within its table.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@return string
function MySql:drop_index(node)
  if node.if_exists and not self:supports_feature("drop_index", "if_exists") then
    refuse(self, "unsupported_feature", self.name .. " has no DROP INDEX IF EXISTS", { feature = "index_if_exists" })
  end
  return "DROP INDEX " .. (node.if_exists and "IF EXISTS " or "") .. self:identifier(node.name) .. " ON "
    .. self:qualified(node.relation_name, node.database_schema)
end

return { MySqlTranslator = core.finalise(MySql) }
