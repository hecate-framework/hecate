-- The unit of work (Fowler, PoEAA): it tracks the entities loaded, added and removed during one business transaction,
-- keeps one instance per identity (the identity map), and writes the change set in one database transaction.
-- It owns one pooled connection for its life (ADR 0011) and is meant for one task tree (documented, not enforced:
-- OQ-190).
global <const> require, type, error, pairs, ipairs, next, pcall, math, table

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
--- Sends a statement, a text or a node of `hecate.query`, and returns its result. The bound is that of the drivers of
--- Hecate; the work of the database is not counted.
--- Complexity: time O(n * d + m), space O(n + m)
--- n length of the statement as text and size of the parameters
--- d depth of the tree of a node (1 for a text)
--- m size of the result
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
--- Complexity: time O(1), space O(1)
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

-- A plain table (a list or a JSON object of a driver) is copied, so that a change made in place is found. Instances and
-- values of value classes are kept as they are.
local function copy(value)
  if type(value) ~= "table" or value == sql.NULL or core.class_of(value) ~= nil then return value end
  local result = {}
  for key, item in pairs(value) do result[key] = copy(item) end
  return result
end

local function same(left, right)
  if left == right then return true end
  if type(left) ~= "table" or type(right) ~= "table" or core.class_of(left) ~= nil or core.class_of(right) ~= nil then
    return false
  end
  for key, item in pairs(left) do
    if not same(item, right[key]) then return false end
  end
  for key in pairs(right) do
    if left[key] == nil then return false end
  end
  return true
end

local function copy_attributes(meta, entity)
  local values = {}
  for _, name in ipairs(meta.attribute_names) do values[name] = copy(entity[name]) end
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
--- Complexity: time O(1), space O(1)
---@async
---@return hecate.orm.Connection
function UnitOfWork:connection()
  self:_check_open()
  if not self._connection then
    local acquired = self._pool:acquire() --[[@as hecate.orm.Connection]]
    -- acquiring suspends: another computation of the task tree may have borrowed, or closed, meanwhile
    if self._connection or self._closed then
      self._pool:release(acquired)
      self:_check_open()
    else
      self._connection = acquired
    end
  end
  return self._connection --[[@as hecate.orm.Connection]]
end

--- The repository of an entity class for this unit of work, created at first use.
--- The bound is that of the first call for a class; later calls are O(1).
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes of the class
--- s number of associations of the class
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
--- Complexity: time O(1), space O(1)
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
--- Raises `hecate.core.ArgumentError` for a name that is not an association of the entity or for entities of several
--- classes, and `hecate.core.StateError` when an entity is not tracked by this unit of work.
--- Complexity: time O(p * n + m * k), space O(n + m)
--- p number of association paths, counted by level
--- n number of entities of a level
--- m number of tuples read
--- k number of key attributes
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
  require("hecate.orm.loading").load(self, entities, paths)
  -- counted once the names are known to be associations: a refused name is never logged
  if #entities == 1 then
    for _, path in ipairs(paths) do self:_count_single_load(entities[1], path:match("^[^.]+")) end
  end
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

--- Registers a new entity: it is inserted by the next `commit`. An entity marked by `remove` is managed again (the
--- removal is cancelled). Raises `hecate.core.StateError` if it is already tracked.
--- Complexity: time O(1) amortised, space O(1)
---@param entity table  an instance of a class that declares `orm.Entity`
---@return table entity
function UnitOfWork:add(entity)
  self:_check_open()
  local meta = metadata_of(entity)
  local existing = self._records[entity]
  if existing then
    if existing.state ~= "removed" then error(state_error("the entity is already tracked"), 2) end
    existing.state = "managed" -- its tuple is still there
    return entity
  end
  local record = { state = "new", metadata = meta }
  self._records[entity] = record
  self._order[#self._order + 1] = entity
  return entity
end

--- Registers an entity read from the database as managed, or returns the instance already in the identity map.
--- Complexity: time O(a), space O(a)
--- a size of the attributes of the tuple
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
  self._records[entity] = { state = "managed", metadata = meta, snapshot = copy_attributes(meta, values),
    identity = identity }
  self._identities[identity] = entity
  self._order[#self._order + 1] = entity
  return entity
end

--- The entity of `class` with this key if the unit of work holds it, without a query.
--- Complexity: time O(k), space O(k)
--- k total length of the key values
---@param class table
---@param ... any  the key values, in the order of `key_names`
---@return table|nil
function UnitOfWork:get(class, ...)
  return self._identities[identity_of(of(class), { ... })]
end

--- Marks an entity for deletion at the next `commit`; an entity that was never written is just forgotten.
--- Complexity: time O(n), space O(1)
--- n number of tracked entities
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
--- Complexity: time O(1), space O(1)
---@param entity table
---@return string|nil
function UnitOfWork:state(entity)
  local record = self._records[entity]
  return record and record.state or nil
end

local function changed_names(record, entity)
  local names = {}
  for _, name in ipairs(record.metadata.attribute_names) do
    local value, before = entity[name], record.snapshot[name]
    if value ~= before and not same(value, before) then names[#names + 1] = name end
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

-- The foreign keys between the classes of `metadatas`, by the class that holds them: `{ names, parent }` means that the
-- values of `names` are the key of an instance of `parent`.
local function foreign_keys(metadatas)
  local present, held = {}, {}
  for _, meta in ipairs(metadatas) do present[meta], held[meta] = true, {} end
  for _, meta in ipairs(metadatas) do
    for _, name in ipairs(meta.association_names) do
      -- a link relation holds no foreign key of an entity: its declaration is not even resolved here
      if meta._associations[name].kind ~= "many_to_many" then
        local association = meta:association(name)
        local target = association.target
        if present[target] then
          if association.kind == "belongs_to" then
            table.insert(held[meta], { names = association.source, parent = target })
          else
            table.insert(held[target], { names = association.target_names, parent = meta })
          end
        end
      end
    end
  end
  return held
end

-- The entities with each one after those of the list it refers to by a foreign key (PoEAA, Unit of Work: the order of
-- the writes respects referential integrity); otherwise in the order given. `values` gives the attribute values to read
-- (the entity, or its snapshot). A cycle of references cannot be ordered: one of them is ignored.
local function by_dependency(records, entities, values)
  if #entities < 2 then return entities end
  local metadatas, known = {}, {}
  for _, entity in ipairs(entities) do
    local meta = records[entity].metadata
    if not known[meta] then known[meta], metadatas[#metadatas + 1] = true, meta end
  end
  local held = foreign_keys(metadatas)
  local keys, referring = {}, false
  for _, meta in ipairs(metadatas) do
    keys[meta] = {}
    referring = referring or #held[meta] > 0
  end
  if not referring then return entities end
  for _, entity in ipairs(entities) do
    local meta = records[entity].metadata
    local key = {}
    for index, name in ipairs(meta.key_names) do key[index] = values(entity)[name] end
    if #key == #meta.key_names then keys[meta][metadata.encode(key)] = entity end
  end
  local function parents(entity)
    local found = {}
    for _, foreign in ipairs(held[records[entity].metadata]) do
      local key = {}
      for index, name in ipairs(foreign.names) do key[index] = values(entity)[name] end
      if #key == #foreign.names then
        local parent = keys[foreign.parent][metadata.encode(key)]
        if parent and parent ~= entity then found[#found + 1] = parent end
      end
    end
    return found
  end
  local ordered, seen = {}, {}
  -- an explicit stack: a long chain of references (a tree) must not exhaust the call stack
  for _, root in ipairs(entities) do
    local stack = { root }
    while #stack > 0 do
      local entity = stack[#stack]
      if seen[entity] == nil then
        seen[entity] = "open"
        local found = parents(entity)
        for index = #found, 1, -1 do
          if seen[found[index]] == nil then stack[#stack + 1] = found[index] end
        end
      else
        stack[#stack] = nil
        if seen[entity] == "open" then
          seen[entity] = "done"
          ordered[#ordered + 1] = entity
        end
      end
    end
  end
  return ordered
end

local function reversed(list)
  local result = {}
  for index = #list, 1, -1 do result[#result + 1] = list[index] end
  return result
end

--- The change set: the entities `commit` would insert, update and delete, in the order it writes them. An entity that
--- refers to another one of the set by a declared association is inserted after it and deleted before it; otherwise
--- inserts keep the registration order and deletes the reverse one.
--- Complexity: time O(n * (a + f)), space O(n)
--- n number of tracked entities
--- a size of the attributes of an entity
--- f number of associations of its class
---@return { inserts: table[], updates: table[], deletes: table[] }
function UnitOfWork:changes()
  local inserts, updates, deletes = {}, {}, {}
  for _, entity in ipairs(self._order) do
    local record = self._records[entity]
    if record.state == "new" then
      inserts[#inserts + 1] = entity
    elseif record.state == "removed" then
      deletes[#deletes + 1] = entity
    elseif #changed_names(record, entity) > 0 then
      updates[#updates + 1] = entity
    end
  end
  local records = self._records
  return {
    inserts = by_dependency(records, inserts, function(entity) return entity end),
    updates = updates,
    deletes = reversed(by_dependency(records, deletes, function(entity) return records[entity].snapshot end)),
  }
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
    else
      -- the last inserted identifier is the key the database generated; other generated attributes are not read back
      local unset = {}
      for _, name in ipairs(meta.key_names) do
        if meta:is_generated(name) and entity[name] == nil then unset[#unset + 1] = name end
      end
      if #unset == 1 then entity[unset[1]] = result:last_insert_id() end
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
end

--- Writes the change set, in the order of `changes`: inserts, then updates, then deletes, all in one transaction. An empty change set opens no transaction and acquires no connection. When a statement
--- fails the transaction is rolled back, the error is raised again, and the tracked entities keep the state they had
--- before the commit.
--- Complexity: time O(n * (a + f)), space O(n * a)
--- n number of tracked entities
--- a size of the attributes of an entity
--- f number of associations of its class
---@async
function UnitOfWork:commit()
  self:_check_open()
  local set = self:changes()
  if #set.inserts + #set.updates + #set.deletes == 0 then return end
  local connection = self:connection()
  local saved = {}
  for _, entity in ipairs(self._order) do
    local record = self._records[entity]
    saved[entity] = { record = record, state = record.state, snapshot = record.snapshot, identity = record.identity }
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
      local record = before.record
      self._records[entity] = record
      if record.identity and record.identity ~= before.identity then self._identities[record.identity] = nil end
      record.state, record.snapshot, record.identity = before.state, before.snapshot, before.identity
      if before.identity then self._identities[before.identity] = entity end
    end
    error(failure, 0)
  end
  if next(set.deletes) ~= nil then
    local kept = {}
    for _, entity in ipairs(self._order) do
      if self._records[entity] ~= nil then kept[#kept + 1] = entity end
    end
    self._order = kept
  end
end

--- Gives the connection back to the pool and forgets every tracked entity. Closing twice is allowed.
--- Complexity: time O(1), space O(1)
---@async
function UnitOfWork:close()
  if self._closed then return end
  self._closed = true
  local connection = self._connection
  self._connection, self._order, self._identities, self._loaded = nil, {}, {}, core.weak_table("k")
  self._records = core.weak_table("k")
  if connection then self._pool:release(connection) end
end

--- Closes the unit of work when its `<close>` variable goes out of scope.
--- Complexity: time O(1), space O(1)
---@async
function UnitOfWork:__close() self:close() end

return { UnitOfWork = core.finalise(UnitOfWork) }
