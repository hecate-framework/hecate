-- The result of a statement: tuples, attribute metadata, affected count, last inserted identifier.
global <const> require, error, type, ipairs, math

local core = require("hecate.core")

--- The description of one attribute (column) of a result.
---@class hecate.sql.Column
---@field name string
---@field type? string  the database's own type name

--- What a driver gives to `ResultSet`.
---@class hecate.sql.ResultSetFields
---@field columns hecate.sql.Column[]
---@field rows? any[][]  positional values, in the order of `columns`; absent values are `sql.NULL`
---@field tuples? table[]  ready-made tuples, instead of `rows`: tables reachable by position and by attribute name, used as they are (not copied or checked)
---@field affected? integer  rows changed by `INSERT`, `UPDATE` or `DELETE` (default 0)
---@field last_insert_id? any  the identifier the database generated, when it reports one

--- The materialised result of one statement. A tuple is a table reachable by attribute name and by position.
---@class hecate.sql.ResultSet
---@overload fun(fields: hecate.sql.ResultSetFields): hecate.sql.ResultSet
local ResultSet = core.class("ResultSet")

--- Initialises a result.
---
--- Raises `hecate.core.ArgumentError` when a row does not hold one value per column.
--- Complexity: time O(r * c), space O(r * c)
--- r number of `rows` (0 with `tuples`)
--- c number of columns
---@param fields hecate.sql.ResultSetFields
function ResultSet:init(fields)
  local columns, rows = fields.columns or {}, fields.rows or {}
  local width = #columns
  local tuples = fields.tuples or {}
  for index, row in ipairs(fields.tuples and {} or rows) do
    if #row < width then
      error(core.ArgumentError(("sql.ResultSet: row %d has %d values for %d columns"):format(index, #row, width)), 2)
    end
    local tuple = {}
    for position, column in ipairs(columns) do
      local value = row[position]
      tuple[position] = value
      tuple[column.name] = value
    end
    tuples[index] = tuple
  end
  self._columns, self._tuples = columns, tuples
  self._affected = fields.affected or 0
  self._last_insert_id = fields.last_insert_id
end

--- Returns the attribute metadata, in order.
--- Complexity: time O(1), space O(1)
---@return hecate.sql.Column[]
function ResultSet:columns() return self._columns end

--- Returns the number of tuples.
--- Complexity: time O(1), space O(1)
---@return integer
function ResultSet:count() return #self._tuples end

--- Returns the number of rows an `INSERT`, `UPDATE` or `DELETE` changed (0 for a query).
--- Complexity: time O(1), space O(1)
---@return integer
function ResultSet:affected() return self._affected end

--- Returns the identifier the database generated for the last inserted row, or `nil` when it does not report one.
--- Complexity: time O(1), space O(1)
---@return any|nil
function ResultSet:last_insert_id() return self._last_insert_id end

--- Returns an iterator over the tuples, for `for row in rs:rows() do`.
--- Complexity: time O(1), space O(1)
---@return fun(): table|nil
function ResultSet:rows()
  local index, tuples = 0, self._tuples
  return function()
    index = index + 1
    return tuples[index]
  end
end

--- Returns the first tuple, or `nil` when the result is empty.
--- Complexity: time O(1), space O(1)
---@return table|nil
function ResultSet:first() return self._tuples[1] end

--- Returns the first value of the first tuple, or `nil` when the result is empty.
--- Complexity: time O(1), space O(1)
---@return any|nil
function ResultSet:scalar()
  local tuple = self._tuples[1]
  return tuple and tuple[1]
end

return core.finalise(ResultSet)
