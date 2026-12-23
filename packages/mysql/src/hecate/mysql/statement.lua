-- A prepared statement of a MySQL or MariaDB connection (binary protocol), reusable until closed.
global <const> require, error

local core = require("hecate.core")
local sql = require("hecate.sql")

--- A prepared statement, reusable until closed.
---@class hecate.mysql.Statement
---@field private _connection hecate.mysql.Connection
---@field private _id integer
---@field private _order (integer|string)[]
---@field private _count integer
---@field private _columns integer
---@field private _closed boolean
---@overload fun(connection: hecate.mysql.Connection, id: integer, order: (integer|string)[], count: integer, columns: integer): hecate.mysql.Statement
local Statement = core.class("Statement", nil, { implements = { sql.Statement } })

---@private
function Statement:init(connection, id, order, count, columns)
  self._connection, self._id, self._order, self._count, self._columns, self._closed = connection, id, order, count, columns, false
end

--- Runs the statement with `parameters` (*suspends*): a list for `$1` placeholders, a table for `:name` ones. Use `sql.NULL`
--- to bind NULL.
---@async
---@param parameters? table
---@return hecate.sql.ResultSet
function Statement:execute(parameters)
  if self._closed then error(core.StateError("mysql.Statement: the statement is closed"), 2) end
  local values = #self._order > 0 and sql.bind(self._order, parameters or {}) or (parameters or {})
  if #values ~= self._count then
    error(core.ArgumentError(("mysql.Statement: the statement takes %d parameters, %d given"):format(self._count, #values)), 2)
  end
  return self._connection:_run_statement(self._id, values)
end

--- The same as `execute`.
---@async
---@param parameters? table
---@return hecate.sql.ResultSet
function Statement:query(parameters) return self:execute(parameters) end

--- Releases the statement on the server (idempotent).
---@async
function Statement:close()
  if self._closed then return end
  self._closed = true
  self._connection:_close_statement(self._id)
end

function Statement:__close() self:close() end

return core.finalise(Statement)
