-- Repositories: typed finders over the entities of one class, reading through a unit of work so that every entity
-- read is tracked and every identity has one instance. Custom repositories derive from `Repository`.
global <const> require, type, error, pairs, ipairs, next, select, table

local core = require("hecate.core")
local query = require("hecate.query")
local metadata = require("hecate.orm.metadata")

--- Options of a finder.
---@class hecate.orm.FindOptions
---@field order? hecate.query.Expression[]  ordering expressions, e.g. `meta:attribute("id"):descending()`
---@field limit? integer
---@field offset? integer
---@field with? string[]  associations to load with the entities, one query per association and level (`"orders.items"`)

--- The repository of one entity class.
---@class hecate.orm.Repository
---@field unit_of_work hecate.orm.UnitOfWork
---@field metadata hecate.orm.Metadata
---@overload fun(unit_of_work: hecate.orm.UnitOfWork, class: table): hecate.orm.Repository
local Repository = core.class("Repository")

--- Binds the repository to a unit of work and an entity class.
---
--- Raises `hecate.core.ArgumentError` when `class` does not declare `orm.Entity`.
--- The bound is that of the first use of a class; later calls are O(1).
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes of the class
--- s number of associations of the class
---@param unit_of_work hecate.orm.UnitOfWork
---@param class table
function Repository:init(unit_of_work, class)
  self.unit_of_work, self.metadata = unit_of_work, metadata.of(class)
end

local function equality(meta, values)
  local predicate
  local names = {}
  for name in pairs(values) do names[#names + 1] = name end
  table.sort(names)
  for _, name in ipairs(names) do
    local value = values[name]
    -- a list is the value of an array attribute
    local declared = meta.types[name]
    if declared and declared.kind == "array_type" then value = meta:bindable(name, value) end
    local part = meta:attribute(name):equals(value)
    predicate = predicate and query.conjunction(predicate, part) or part
  end
  return predicate
end

--- The entities whose attributes satisfy `predicate` (an expression over `metadata:attribute(name)`), or all of them
--- when it is `nil`. Entities already in the identity map are returned as the same instances. The cost of `options.with`
--- is that of `UnitOfWork:load`.
--- Complexity: time O(n * a), space O(n * a)
--- n number of tuples read
--- a size of the attributes of a tuple
---@async
---@param predicate? hecate.query.Expression
---@param options? hecate.orm.FindOptions
---@return table[] entities
function Repository:where(predicate, options)
  options = options or {}
  ---@type hecate.query.QueryExpression
  local expression = query.from(self.metadata.relation)
  if predicate ~= nil then expression = expression:selection(predicate) end
  if options.order and #options.order > 0 then expression = expression:ordering(table.unpack(options.order)) end
  -- the offset first: `query` refuses an offset applied on a limit
  if options.offset then expression = expression:offset(options.offset) end
  if options.limit then expression = expression:limit(options.limit) end
  local result = self.unit_of_work:connection():query(expression)
  local entities = {}
  for tuple in result:rows() do
    entities[#entities + 1] = self.unit_of_work:attach(self.metadata.class, tuple)
  end
  if options.with and #options.with > 0 then self.unit_of_work:load(entities, options.with) end
  return entities
end

--- Every entity of the class.
--- Complexity: time O(n * a), space O(n * a)
--- n number of tuples read
--- a size of the attributes of a tuple
---@async
---@param options? hecate.orm.FindOptions
---@return table[]
function Repository:all(options) return self:where(nil, options) end

--- The entity with this key (in the order of `key_names`), or `nil`. The identity map answers first, without a query.
---
--- Raises `hecate.core.ArgumentError` unless every key attribute is given a value.
--- Complexity: time O(a), space O(a)
--- a size of the key values and of the attributes of the entity
---@async
---@param ... any
---@return table|nil
function Repository:find(...)
  local key, names, count = { ... }, self.metadata.key_names, select("#", ...)
  if count ~= #names then
    error(core.ArgumentError(("orm.Repository: %s has a key of %d attribute(s), got %d value(s)")
      :format(core.name(self.metadata.class), #names, count)), 2)
  end
  for index = 1, count do
    -- an unset value must not widen the query to the other part of the key
    if key[index] == nil then
      error(core.ArgumentError(("orm.Repository: the key attribute %s of %s is nil"):format(names[index],
        core.name(self.metadata.class))), 2)
    end
  end
  local known = self.unit_of_work:get(self.metadata.class, ...)
  if known then return known end
  local values = {}
  for index, name in ipairs(names) do values[name] = key[index] end
  return self:where(equality(self.metadata, values), { limit = 1 })[1]
end

--- The entities whose named attributes equal the given values (`{ email = "a@b.c" }`).
---
--- Raises `hecate.core.ArgumentError` for an attribute the entity does not declare or an empty table.
--- Complexity: time O(v log v + n * a), space O(v + n * a)
--- v number of values given
--- n number of tuples read
--- a size of the attributes of a tuple
---@async
---@param values table<string, any>
---@param options? hecate.orm.FindOptions
---@return table[]
function Repository:find_by(values, options)
  if type(values) ~= "table" or next(values) == nil then
    error(core.ArgumentError("orm.Repository:find_by expects a non-empty table of attribute values"), 2)
  end
  return self:where(equality(self.metadata, values), options)
end

--- The first entity whose named attributes equal the given values, or `nil`.
--- Complexity: time O(v log v + a), space O(v + a)
--- v number of values given
--- a size of the attributes of a tuple
---@async
---@param values table<string, any>
---@return table|nil
function Repository:find_one_by(values)
  local options = { limit = 1 }
  return self:find_by(values, options)[1]
end

return { Repository = core.finalise(Repository) }
