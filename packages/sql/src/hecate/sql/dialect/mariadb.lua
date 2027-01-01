-- The MariaDB dialect (MariaDB 10.5 and later): MySQL's quoting, placeholders and escapes, plus `INSERT ... RETURNING` and
-- `DELETE ... RETURNING` (from 10.5; there is no `UPDATE ... RETURNING`), `CREATE INDEX IF NOT EXISTS` and
-- `DROP INDEX IF EXISTS`.
global <const> require

local core = require("hecate.core")
local mysql = require("hecate.sql.dialect.mysql")

--- Translates the expression tree to MariaDB.
---@class hecate.sql.MariaDbTranslator : hecate.sql.MySqlTranslator
local MariaDb = core.class("MariaDbTranslator", mysql.MySqlTranslator)
--- The dialect name, as reported by `driver:descriptor().dialect`.
MariaDb.name = "mariadb"
--- `DECIMAL(M, D)`: M up to 65 and D up to 38; `VARCHAR` as MySQL.
MariaDb.limits = { decimal_precision = 65, decimal_scale = 38, varchar_length = 16383 }
--- `DROP INDEX IF EXISTS` is available.
MariaDb.index_if_exists = true

--- `RETURNING` on an `insert` or a `delete`, when the server is 10.5 or later (`descriptor.version`; a driver that reports
--- `capabilities.returning` as a boolean decides instead). An unknown version is not enough: the statement is refused
--- rather than sent to a server that may not have it.
--- Complexity: time O(n), space O(n)
--- n length of the server version text
---@param kind string
---@return boolean
function MariaDb:allows_returning(kind)
  if kind ~= "insert" and kind ~= "delete" then return false end
  local reported = self:reported_returning()
  if reported ~= nil then return reported end
  return self:version_at_least(10, 5)
end

return { MariaDbTranslator = core.finalise(MariaDb) }
