-- The SQL Server dialect (SQL Server 2016 and later; Transact-SQL): identifiers quoted with `[` and `]` (`]` doubled
-- inside), numbered placeholders `@p1`, strings as `N'...'` (the quote doubled, the backslash ordinary), booleans as the
-- `bit` values 1 and 0, `IDENTITY(1,1)`, paging with `OFFSET ... FETCH` (which needs an `ORDER BY`), and `OUTPUT` in the
-- place of `RETURNING`.
global <const> require, ipairs, tostring, table, pcall, error

local core = require("hecate.core")
local translator = require("hecate.sql.translator")

local Base <const> = translator.Translator
local refuse <const> = translator.refuse

--- Translates the expression tree to SQL Server.
---@class hecate.sql.SqlServerTranslator : hecate.sql.Translator
local SqlServer = core.class("SqlServerTranslator", Base)
--- The dialect name, as reported by `driver:descriptor().dialect`.
SqlServer.name = "sqlserver"
--- `decimal` takes up to 38 digits; `nvarchar(n)` up to 4000 characters (above that only `MAX`, which is the `text` type).
SqlServer.limits = { decimal_precision = 38, varchar_length = 4000 }
--- There is no `NULLS FIRST`/`NULLS LAST`: the ordering of nulls is emulated.
SqlServer.native_nulls_ordering = false

--- Transact-SQL, "Database Identifiers": a delimited identifier is written between `[` and `]`, and `]` is doubled.
--- Complexity: time O(n), space O(n)
--- n length of the name
---@param name string
---@return string
function SqlServer:quote_identifier(name) return "[" .. name:gsub("%]", "]]") .. "]" end

--- `@p1`, `@p2`, ...
--- Complexity: time O(1), space O(1)
---@param index integer
---@return string
function SqlServer:placeholder(index) return "@p" .. ("%d"):format(index) end

--- Transact-SQL, character string constants: the quote is doubled; the `N` prefix makes the constant Unicode (nvarchar).
--- Complexity: time O(n), space O(n)
--- n length of the value
---@param value string
---@return string
function SqlServer:string_literal(value) return "N'" .. value:gsub("'", "''") .. "'" end

--- There is no boolean type: `bit`, written 1 and 0.
--- Complexity: time O(1), space O(1)
---@param value boolean
---@return string
function SqlServer:boolean_literal(value) return value and "1" or "0" end

local TYPES <const> = {
  text_type = "NVARCHAR(MAX)", boolean_type = "BIT", binary_type = "VARBINARY(MAX)", date_type = "DATE",
  time_type = "TIME(6)", uuid_type = "UNIQUEIDENTIFIER", json_type = "NVARCHAR(MAX)",
}
local INTEGERS <const> = { small = "SMALLINT", normal = "INT", big = "BIGINT" }

--- Complexity: time O(1), space O(1)
---@param node any  a data type node
---@return string
function SqlServer:type_name(node)
  local kind = node.kind
  if TYPES[kind] then return TYPES[kind] end
  if kind == "integer_type" then return INTEGERS[node.size] end
  if kind == "decimal_type" then
    if node.scale ~= nil then return ("DECIMAL(%d, %d)"):format(node.precision, node.scale) end
    return ("DECIMAL(%d)"):format(node.precision)
  end
  if kind == "varchar_type" then return ("NVARCHAR(%d)"):format(node.length) end -- at most 4000 (query)
  if kind == "timestamp_type" then return node.with_time_zone and "DATETIMEOFFSET(6)" or "DATETIME2(6)" end
  refuse(self, "unsupported_shape", "no SQL Server type for " .. tostring(kind), { kind = kind })
  return ""
end

--- Complexity: time O(1), space O(1)
---@return string
function SqlServer:identity_clause() return "IDENTITY(1,1)" end

--- Complexity: time O(1), space O(1)
---@param recursive boolean
---@return string
function SqlServer:with_keyword(recursive) return "WITH " end -- recursion needs no keyword

--- `INTERSECT` and `EXCEPT` have no `ALL`.
--- Complexity: time O(1), space O(1)
---@param kind string
---@param feature string
---@return boolean
function SqlServer:supports_feature(kind, feature)
  if (kind == "intersection" or kind == "difference") and feature == "all" then return false end
  return Base.supports_feature(self, kind, feature)
end

--- An alteration of an attribute is refused wherever it stands (`alteration`).
--- Complexity: time O(1), space O(1)
---@param kind string
---@return boolean
function SqlServer:writes(kind)
  if kind == "alter_attribute" then return false end
  return Base.writes(self, kind)
end

--- Complexity: time O(1), space O(1)
---@param node any
---@return string
function SqlServer:set_operator(node)
  if node.all and not self:supports_feature(node.kind, "all") then
    refuse(self, "unsupported_feature", "sqlserver has only UNION ALL, not INTERSECT ALL or EXCEPT ALL", { feature = "set_all" })
  end
  return Base.set_operator(self, node)
end

--- `OFFSET n ROWS FETCH NEXT m ROWS ONLY` belongs to `ORDER BY`: a query without ordering is refused (a placeholder ordering
--- such as `ORDER BY (SELECT NULL)` would return unspecified rows), and so is a set operation, which has no ordering here.
--- Complexity: time O(1), space O(1)
---@param limit any
---@param offset any
---@param ordered boolean
---@param is_set boolean
---@return string
function SqlServer:paging(limit, offset, ordered, is_set)
  if limit == nil and offset == nil then return "" end
  if not ordered or is_set then
    refuse(self, "ordering_required", "sqlserver pages with OFFSET ... FETCH, which needs an ORDER BY: add ordering() to the query",
      { feature = "paging" })
  end
  local skipped = offset ~= nil and self:count(offset) or "0"
  local text = " OFFSET " .. skipped .. " ROWS"
  if limit ~= nil then
    local rows = self:count(limit)
    if rows == "0" then
      refuse(self, "unsupported_feature", "sqlserver cannot fetch 0 rows: FETCH NEXT needs at least 1", { feature = "fetch_zero" })
    end
    text = text .. " FETCH NEXT " .. rows .. " ROWS ONLY"
  end
  return text
end

--- Complexity: time O(1), space O(1)
---@param action string
---@return string
function SqlServer:referential_action(action)
  if action == "restrict" then
    refuse(self, "unsupported_feature", "sqlserver has no RESTRICT: use no_action", { feature = "restrict" })
  end
  return Base.referential_action(self, action)
end

-- OUTPUT ---------------------------------------------------------------------------------------------------------------

--- The statement carries its `returning` items as an `OUTPUT` clause, written by `output_clause`.
--- Complexity: time O(1), space O(1)
---@param node any
---@return string
function SqlServer:returning(node) return "" end

--- The attributes of `OUTPUT` are the new tuple (`INSERTED`) or the removed one (`DELETED`), whatever the qualifier:
--- `query` already checked that they belong to the target.
--- Complexity: time O(n), space O(n)
--- n length of the name
---@param node any
---@return string
function SqlServer:attribute_reference(node)
  if self._output ~= nil then return self._output .. "." .. self:identifier(node.name) end
  return Base.attribute_reference(self, node)
end

--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any  an `insert`, `update` or `delete`
---@return string
function SqlServer:output_clause(node)
  if node.returning_items == nil then return "" end
  self._output = node.kind == "delete" and "DELETED" or "INSERTED"
  local ok, text = pcall(self.join_list, self, node.returning_items, Base.item, ", ")
  self._output = nil
  if not ok then error(text, 0) end
  return "OUTPUT " .. text
end

--- `UPDATE alias SET ... FROM table AS alias WHERE ...` when the relation has an alias (Transact-SQL cannot alias the target
--- of an `UPDATE` otherwise).
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function SqlServer:update(node)
  if node.relation.alias == nil then return Base.update(self, node) end
  local assignments = {}
  for index, assignment in ipairs(node.assignments) do
    assignments[index] = self:identifier(assignment.name) .. " = " .. self:expression(assignment.value)
  end
  local text = "UPDATE " .. self:identifier(node.relation.alias) .. " SET " .. table.concat(assignments, ", ")
  local output = self:output_clause(node)
  if output ~= "" then text = text .. " " .. output end
  return text .. " FROM " .. self:relation_reference(node.relation, true) .. self:where_clause(node)
end

--- `DELETE alias FROM table AS alias WHERE ...` when the relation has an alias.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param node any
---@return string
function SqlServer:delete(node)
  if node.relation.alias == nil then return Base.delete(self, node) end
  local text = "DELETE " .. self:identifier(node.relation.alias)
  local output = self:output_clause(node)
  if output ~= "" then text = text .. " " .. output end
  return text .. " FROM " .. self:relation_reference(node.relation, true) .. self:where_clause(node)
end

-- Definitions ----------------------------------------------------------------------------------------------------------

--- `ADD` without `COLUMN`; a rename goes through `sp_rename` (the name of the object is a string literal, written with
--- every part quoted, then escaped); there is no `ALTER COLUMN ... TYPE`/`SET NOT NULL`: `ALTER COLUMN` restates the whole
--- definition, and a default is a named constraint.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@param alteration any
---@return string
function SqlServer:alteration(node, alteration)
  local kind = alteration.kind
  if kind == "add_attribute" then
    return "ALTER TABLE " .. self:qualified(node.name, node.database_schema) .. " ADD "
      .. self:attribute_definition(alteration.attribute)
  elseif kind == "rename_attribute" then
    local path = self:qualified(node.name, node.database_schema) .. "." .. self:identifier(alteration.name)
    return "EXEC sp_rename " .. self:literal(path) .. ", " .. self:literal(alteration.new_name) .. ", N'COLUMN'"
  elseif kind == "alter_attribute" then
    refuse(self, "unsupported_feature", "sqlserver restates the whole definition to alter a column: use raw_definition",
      { feature = "alter_attribute" })
  end
  return Base.alteration(self, node, alteration)
end

--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@return string
function SqlServer:rename_relation(node)
  return "EXEC sp_rename " .. self:literal(self:qualified(node.name, node.database_schema)) .. ", " .. self:literal(node.new_name)
end

--- `DROP INDEX [IF EXISTS] name ON table`.
--- Complexity: time O(n), space O(n)
--- n length of the written text
---@param node any
---@return string
function SqlServer:drop_index(node)
  return "DROP INDEX " .. (node.if_exists and "IF EXISTS " or "") .. self:identifier(node.name) .. " ON "
    .. self:qualified(node.relation_name, node.database_schema)
end

return { SqlServerTranslator = core.finalise(SqlServer) }
