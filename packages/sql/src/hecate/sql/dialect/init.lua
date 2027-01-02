-- The registry of the translators and the entry point of `connection:execute(expression)`: the translator is selected from
-- the descriptor (`{ dialect, version, capabilities }`) that the driver reports (data-access.md, "Translation to a dialect").
global <const> require, type, ipairs, pairs, error, tostring

local core = require("hecate.core")
local query = require("hecate.query")
local errors = require("hecate.sql.errors")

---@class hecate.sql.dialect
local M = {}

--- The translators by dialect name, loaded on first use.
---@type table<string, { [1]: string, [2]: string }>  module and class name
local MODULES <const> = {
  postgresql = { "hecate.sql.dialect.postgresql", "PostgreSqlTranslator" },
  mysql = { "hecate.sql.dialect.mysql", "MySqlTranslator" },
  mariadb = { "hecate.sql.dialect.mariadb", "MariaDbTranslator" },
  sqlite = { "hecate.sql.dialect.sqlite", "SqliteTranslator" },
  sqlserver = { "hecate.sql.dialect.sqlserver", "SqlServerTranslator" },
}

--- The translator class of the dialect that a driver's descriptor names.
---
--- Raises `hecate.sql.TranslationError` (`unsupported_dialect`) for a dialect without translator.
--- Complexity: time O(1), space O(1)
---@param descriptor { dialect: string, [string]: any }
---@return hecate.sql.Translator translator  a new instance
function M.translator_for(descriptor)
  local name = type(descriptor) == "table" and descriptor.dialect or nil
  local entry = type(name) == "string" and MODULES[name] or nil
  if entry == nil then
    error(errors.TranslationError(("sql.dialect: no translator for the dialect %s"):format(tostring(name)),
      { context = { reason = "unsupported_dialect", dialect = tostring(name) } }), 0)
  end
  return require(entry[1])[entry[2]](descriptor)
end

--- The descriptor of a driver for `dialect`: `{ dialect, version, capabilities }` where `capabilities` holds what the dialect
--- fixes (`transactional_ddl`, `type_limits`) next to what the driver reports (`extra`, which wins). A driver builds its
--- descriptor with it, so that `migration` and the pool read the same keys from every driver.
--- Complexity: time O(n), space O(n)
--- n number of extra capabilities
---@param dialect string
---@param version string
---@param extra? table<string, any>  the capabilities that the driver knows (`returning`, ...)
---@return { dialect: string, version: string, capabilities: table }
function M.describe(dialect, version, extra)
  local capabilities = M.translator_for({ dialect = dialect }):capabilities()
  for key, value in pairs(extra or {}) do capabilities[key] = value end
  return { dialect = dialect, version = version, capabilities = capabilities }
end

--- Translates `expression` for the dialect of `descriptor`: the statements to send, in order (see `Translator:translate`).
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param descriptor { dialect: string, [string]: any }
---@param expression hecate.query.Node
---@return hecate.sql.TranslatedStatement[] statements
function M.translate(descriptor, expression) return M.translator_for(descriptor):translate(expression) end

--- Whether `value` is a node of an expression tree (what `connection:execute` translates instead of sending as text).
--- Complexity: time O(1), space O(1)
---@param value any
---@return boolean
function M.is_expression(value) return type(value) == "table" and core.is_instance_of(value, query.Node) end

--- Translates `expression` with the dialect of the connection's descriptor and sends each statement with `method`
--- (`execute` or `query`); the answer is the one of the last statement. This is what `connection:execute(expression)` of a
--- driver calls.
--- Complexity: time O(n * d), space O(n)
--- n length of the written text
--- d depth of the tree
---@param connection table  a connection: `descriptor`, and the `execute` or `query` named by `method`
---@param expression hecate.query.Node
---@param method "execute"|"query"
---@return any result
function M.run(connection, expression, method)
  local statements = M.translate(connection:descriptor(), expression)
  local result
  for _, statement in ipairs(statements) do result = connection[method](connection, statement.text, statement.parameters) end
  return result
end

return M
