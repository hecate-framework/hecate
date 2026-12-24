-- The unit of work (Fowler, PoEAA): it tracks the entities loaded, added and removed during one business transaction,
-- keeps one instance per identity (the identity map), and writes the change set in one database transaction.
-- It owns one pooled connection for its life, and it is bound to the reactor task that created it (ADR 0011).
global <const> require, type, error, pairs, ipairs, pcall, math, table

local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local log = require("hecate.log")
local metadata = require("hecate.orm.metadata")

local of = metadata.of

--- One tracked entity.
---@class hecate.orm.Record
---@field state "new"|"managed"|"removed"
---@field metadata hecate.orm.Metadata
---@field snapshot? table<string, any>  the values read from the database or written by the last commit
---@field identity? string

--- The connection a unit of work lends: the methods of `hecate.sql.Connection` the mapper calls.
---@class hecate.orm.Connection : hecate.sql.Connection
---@field query fun(self: hecate.orm.Connection, statement: string|hecate.query.Node, parameters?: any[]): hecate.sql.ResultSet

--- The unit of work.
---@class hecate.orm.UnitOfWork
---@overload fun(pool: hecate.sql.Pool): hecate.orm.UnitOfWork
local UnitOfWork = core.class("UnitOfWork")

local function state_error(message) return core.StateError("orm.UnitOfWork: " .. message) end

--- Detection of the N+1 pattern: `load` called for one entity at a time, again and again, for one association.
---@class hecate.orm.NPlusOneOptions
---@field threshold? integer  number of single-entity loads of one association that triggers the warning (default 10)
---@field logger? hecate.log.Logger  receives `orm.n_plus_one` (warning), once per association and class (default: `log.default()`)

--- Options of a unit of work.
---@class hecate.orm.UnitOfWorkOptions
---@field n_plus_one? hecate.orm.NPlusOneOptions|false  `false` turns the detector off

local DEFAULT_N_PLUS_ONE_THRESHOLD = 10

--- Creates a unit of work lending connections from `pool`. No connection is acquired before the first statement.
---
--- Raises `hecate.core.ArgumentError` for an invalid pool or option.
---@param pool hecate.sql.Pool
---@param options? hecate.orm.UnitOfWorkOptions
function UnitOfWork:init(pool, options)
  if type(pool) ~= "table" or type(pool.acquire) ~= "function" or type(pool.release) ~= "function" then
    error(core.ArgumentError("orm.UnitOfWork: expects a hecate.sql.Pool"), 2)
  end
  options = options or {}
  local detector = options.n_plus_one
  if detector ~= nil and detector ~= false and type(detector) ~= "table" then
    error(core.ArgumentError("orm.UnitOfWork: invalid n_plus_one option: expected a table or false"), 2)
  end
  if detector ~= false then
    detector = detector or {}
    local threshold = detector.threshold or DEFAULT_N_PLUS_ONE_THRESHOLD
    if math.type(threshold) ~= "integer" or threshold < 1 then
      error(core.ArgumentError("orm.UnitOfWork: invalid n_plus_one threshold: expected a positive integer"), 2)
    end
    self._n_plus_one = { threshold = threshold, logger = detector.logger, counts = {} }
  end
  self._pool, self._closed = pool, false
  ---@type hecate.orm.Connection|nil
  self._connection = nil
  self._records = core.weak_table("k") -- entity -> Record
  self._order = {}  -- records in the order they were registered
  self._identities = {} -- identity string -> entity
  self._repositories = core.weak_table("k") -- class -> Repository
  self._loaded = core.weak_table("k") -- entity -> set of the association names loaded
end

local function identity_of(meta, key)
  local name = core.name(meta.class)
  return ("%d:%s%s"):format(#name, name, metadata.encode(key))
end

local function copy_attributes(meta, entity)
  local values = {}
  for _, name in ipairs(meta.attribute_names) do values[name] = entity[name] end
  return values
end

local function metadata_of(entity)
  local class = core.class_of(entity)
  if class == nil then error(core.ArgumentError("orm.UnitOfWork: expects an instance of an entity class"), 3) end
  return of(class)
end

local function from_database(value)
  if value == sql.NULL then return nil end
  return value
end

function UnitOfWork:_check_open()
  if self._closed then error(state_error("the unit of work is closed"), 3) end
end

--- The connection of the unit of work, acquired at first use and kept until `close`.
---@async
---@return hecate.orm.Connection
function UnitOfWork:connection()
  self:_check_open()
  if not self._connection then self._connection = self._pool:acquire() --[[@as hecate.orm.Connection]] end
  return self._connection
end

--- The repository of an entity class for this unit of work, created at first use.
---@param class table
---@return hecate.orm.Repository
function UnitOfWork:repository(class)
  self:_check_open()
  local repository = self._repositories[class]
  if not repository then
    repository = require("hecate.orm.repository").Repository(self, class)
    self._repositories[class] = repository
  end
  return repository
end

function UnitOfWork:_mark_loaded(entity, name)
  local set = self._loaded[entity]
  if not set then set = {}; self._loaded[entity] = set end
  set[name] = true
end

--- Whether the association of an entity was loaded (by `with` or `load`).
---@param entity table
---@param name string
---@return boolean
function UnitOfWork:is_loaded(entity, name)
  local set = self._loaded[entity]
  return set ~= nil and set[name] == true
end

--- Loads associations of tracked entities with one query per association: the result is written in the entity under
--- the name of the association (an entity or `nil` for `belongs_to` and `has_one`, a list for the others). `paths`
--- are association names, or dotted paths such as `"orders.items"` for nested ones. A loaded association is read
--- again from the database.
---
--- Raises `hecate.core.ArgumentError` for a name that is not an association of the entity, and
--- `hecate.core.StateError` when an entity is not managed by this unit of work.
---@async
---@param entities table|table[]  one entity, or a list of entities of one class
---@param paths string|string[]
function UnitOfWork:load(entities, paths)
  self:_check_open()
  if type(paths) == "string" then paths = { paths } end
  if type(paths) ~= "table" then error(core.ArgumentError("orm.UnitOfWork: load expects association names"), 2) end
  for _, path in ipairs(paths) do
    if type(path) ~= "string" then error(core.ArgumentError("orm.UnitOfWork: load expects association names (strings)"), 2) end
  end
  if core.class_of(entities) ~= nil then entities = { entities } end
  for _, entity in ipairs(entities) do
    if self._records[entity] == nil then error(state_error("the entity is not tracked"), 2) end
  end
  if #entities == 1 then
    for _, path in ipairs(paths) do self:_count_single_load(entities[1], path:match("^[^.]+")) end
  end
  require("hecate.orm.loading").load(self, entities, paths)
end

-- Counts the loads of one association for a single entity; at the threshold, warns once (the N+1 pattern: one query
-- per entity instead of one per list, which `with` or `load` of the whole list would run).
function UnitOfWork:_count_single_load(entity, name)
  local detector = self._n_plus_one
  if detector == nil then return end
  local class = core.name(core.class_of(entity))
  local id = class .. "\0" .. name
  local count = (detector.counts[id] or 0) + 1
  detector.counts[id] = count
  if count == detector.threshold then
    (detector.logger or log.default()):warning("orm.n_plus_one", { entity = class, association = name, count = count,
      hint = "load the association for the whole list with `with` or `UnitOfWork:load(list, name)`" })
  end
end

--- Registers a new entity: it is inserted by the next `commit`. Raises `hecate.core.StateError` if it is already tracked.
---@param entity table  an instance of a class that declares `orm.Entity`
---@return table entity
function UnitOfWork:add(entity)
  self:_check_open()
  local meta = metadata_of(entity)
  local existing = self._records[entity]
  if existing and existing.state ~= "removed" then error(state_error("the entity is already tracked"), 2) end
  local record = { state = "new", metadata = meta }
  self._records[entity] = record
  self._order[#self._order + 1] = entity
  return entity
end

--- Registers an entity read from the database as managed, or returns the instance already in the identity map.
---@param class table
---@param tuple table  a result tuple read by attribute name
---@return table entity
function UnitOfWork:attach(class, tuple)
  self:_check_open()
  local meta = of(class)
  local values = {}
  for _, name in ipairs(meta.attribute_names) do values[name] = from_database(tuple[name]) end
  local identity = identity_of(meta, meta:key_of(values))
  local known = self._identities[identity]
  if known then return known end
  local entity = core.allocate(class)
  for name, value in pairs(values) do entity[name] = value end
  self._records[entity] = { state = "managed", metadata = meta, snapshot = values, identity = identity }
  self._identities[identity] = entity
  self._order[#self._order + 1] = entity
  return entity
end

--- The entity of `class` with this key if the unit of work holds it, without a query.
---@param class table
---@param ... any  the key values, in the order of `key_names`
---@return table|nil
function UnitOfWork:get(class, ...)
  return self._identities[identity_of(of(class), { ... })]
end

--- Marks an entity for deletion at the next `commit`; an entity that was never written is just forgotten.
---@param entity table
function UnitOfWork:remove(entity)
  self:_check_open()
  local record = self._records[entity]
  if not record then error(state_error("the entity is not tracked"), 2) end
  if record.state == "new" then
    self._records[entity] = nil
    for index, tracked in ipairs(self._order) do
      if tracked == entity then table.remove(self._order, index) break end
    end
  else
    record.state = "removed"
  end
end

--- The state of an entity: `"new"`, `"managed"`, `"removed"`, or `nil` when it is not tracked.
---@param entity table
---@return string|nil
function UnitOfWork:state(entity)
  local record = self._records[entity]
  return record and record.state or nil
end

local function changed_names(record, entity)
  local names = {}
  for _, name in ipairs(record.metadata.attribute_names) do
    if entity[name] ~= record.snapshot[name] then names[#names + 1] = name end
  end
  return names
end

local function value_of(value)
  if value == nil then return query.null end
  return value
end

local function key_predicate(meta, key)
  local predicate
  for index, name in ipairs(meta.key_names) do
    local part = meta:attribute(name):equals(key[index])
    predicate = predicate and query.conjunction(predicate, part) or part
  end
  return predicate
end

--- The change set: the entities `commit` would insert, update and delete, in that order.
---@return { inserts: table[], updates: table[], deletes: table[] }
function UnitOfWork:changes()
  local set = { inserts = {}, updates = {}, deletes = {} }
  for _, entity in ipairs(self._order) do
    local record = self._records[entity]
    if record.state == "new" then
      set.inserts[#set.inserts + 1] = entity
    elseif record.state == "removed" then
      table.insert(set.deletes, 1, entity)
    elseif #changed_names(record, entity) > 0 then
      set.updates[#set.updates + 1] = entity
    end
  end
  return set
end

local function insert(self, connection, entity, record)
  local meta = record.metadata
  local names, tuple, generated = {}, {}, {}
  for _, name in ipairs(meta.attribute_names) do
    local value = entity[name]
    if meta:is_generated(name) and value == nil then
      generated[#generated + 1] = name
    else
      names[#names + 1], tuple[#tuple + 1] = name, value_of(value)
    end
  end
  local statement = query.insert(meta.relation, names):values(tuple)
  local capabilities = connection:descriptor().capabilities or {}
  if #generated > 0 and capabilities.returning then
    local items = {}
    for index, name in ipairs(generated) do items[index] = meta:attribute(name) end
    statement = statement:returning(table.unpack(items))
  end
  local result = connection:execute(statement)
  if #generated > 0 then
    if capabilities.returning then
      local row = result:first()
      for _, name in ipairs(generated) do entity[name] = from_database(row and row[name]) end
    elseif #generated == 1 then
      entity[generated[1]] = result:last_insert_id()
    end
  end
  for _, name in ipairs(meta.key_names) do
    if entity[name] == nil then error(state_error("the key attribute " .. name .. " is still unset after the insert"), 0) end
  end
  record.snapshot, record.state = copy_attributes(meta, entity), "managed"
  record.identity = identity_of(meta, meta:key_of(entity))
  self._identities[record.identity] = entity
end

local function update(connection, entity, record)
  local meta = record.metadata
  local names = changed_names(record, entity)
  local assignments = {}
  for _, name in ipairs(names) do
    for _, key_name in ipairs(meta.key_names) do
      if name == key_name then
        error(state_error(("the key attribute %q of a %s was changed"):format(name, core.name(meta.class))), 0)
      end
    end
    assignments[name] = value_of(entity[name])
  end
  local old_key = {}
  for index, name in ipairs(meta.key_names) do old_key[index] = record.snapshot[name] end
  connection:execute(query.update(meta.relation, assignments):where(key_predicate(meta, old_key)))
  record.snapshot = copy_attributes(meta, entity)
end

local function delete(self, connection, entity, record)
  local meta = record.metadata
  local key = {}
  for index, name in ipairs(meta.key_names) do key[index] = record.snapshot[name] end
  connection:execute(query.delete(meta.relation):where(key_predicate(meta, key)))
  self._identities[record.identity] = nil
  self._records[entity] = nil
  for index, tracked in ipairs(self._order) do
    if tracked == entity then table.remove(self._order, index) break end
  end
end

--- Writes the change set: inserts in registration order, then updates, then deletes in reverse registration order,
--- all in one transaction. An empty change set opens no transaction and acquires no connection. When a statement
--- fails the transaction is rolled back, the error is raised again, and the tracked entities keep the state they had
--- before the commit.
---@async
function UnitOfWork:commit()
  self:_check_open()
  local set = self:changes()
  if #set.inserts + #set.updates + #set.deletes == 0 then return end
  local connection = self:connection()
  local saved = {}
  for _, entity in ipairs(self._order) do
    local record = self._records[entity]
    saved[entity] = { state = record.state, snapshot = record.snapshot, identity = record.identity }
  end
  local unassigned = {}
  for _, entity in ipairs(set.inserts) do
    local meta = self._records[entity].metadata
    for _, name in ipairs(meta.attribute_names) do
      if meta:is_generated(name) and entity[name] == nil then
        unassigned[#unassigned + 1] = { entity, name }
      end
    end
  end
  local ok, failure = pcall(sql.transaction, connection, function()
    for _, entity in ipairs(set.inserts) do insert(self, connection, entity, self._records[entity]) end
    for _, entity in ipairs(set.updates) do update(connection, entity, self._records[entity]) end
    for _, entity in ipairs(set.deletes) do delete(self, connection, entity, self._records[entity]) end
  end)
  if not ok then
    for _, pair in ipairs(unassigned) do pair[1][pair[2]] = nil end
    for entity, before in pairs(saved) do
      local record = self._records[entity]
      if record == nil then
        record = { metadata = metadata_of(entity) }
        self._records[entity] = record
        self._order[#self._order + 1] = entity
      end
      if record.identity and record.identity ~= before.identity then self._identities[record.identity] = nil end
      record.state, record.snapshot, record.identity = before.state, before.snapshot, before.identity
      if before.identity then self._identities[before.identity] = entity end
    end
    error(failure, 0)
  end
end

--- Gives the connection back to the pool and forgets every tracked entity. Closing twice is allowed.
---@async
function UnitOfWork:close()
  if self._closed then return end
  self._closed = true
  local connection = self._connection
  self._connection, self._order, self._identities, self._loaded = nil, {}, {}, core.weak_table("k")
  if connection then self._pool:release(connection) end
end

function UnitOfWork:__close() self:close() end

return { UnitOfWork = core.finalise(UnitOfWork) }
