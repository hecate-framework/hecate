-- Loading of associations: one query per association and per level for a whole list of entities (explicit eager loading,
-- `with`), or for one entity (`UnitOfWork:load`). The entities found go through the identity map of the unit of work.
global <const> require, type, error, ipairs, table

local core = require("hecate.core")
local query = require("hecate.query")
local sql = require("hecate.sql")
local metadata = require("hecate.orm.metadata")

local of = metadata.of

local join = metadata.encode

-- The deepest nested association path (`"a.b.c.d"`) and the most paths one call accepts.
local MAX_PATH_DEPTH <const> = 4
local MAX_PATHS <const> = 64

local function values_of(source, names)
  local values = {}
  for index, name in ipairs(names) do
    local value = source[name]
    -- a link tuple is read from the database, where NULL is `sql.NULL`
    if value == nil or value == sql.NULL then return nil end
    values[index] = value
  end
  return values
end

-- The predicate "the attributes `names` of `relation` equal one of the tuples of `wanted`".
local function matching(attribute, names, wanted)
  if #names == 1 then
    local items = {}
    for index, tuple in ipairs(wanted) do items[index] = tuple[1] end
    return attribute(names[1]):in_list(items)
  end
  local alternatives = {}
  for index, tuple in ipairs(wanted) do
    local predicate
    for position, name in ipairs(names) do
      local part = attribute(name):equals(tuple[position])
      predicate = predicate and query.conjunction(predicate, part) or part
    end
    alternatives[index] = predicate
  end
  if #alternatives == 1 then return alternatives[1] end
  return query.disjunction(table.unpack(alternatives))
end

-- Unique tuples of the values the entities hold in `names`, skipping an entity whose value is unset.
local function wanted_of(entities, names)
  local wanted, seen = {}, {}
  for _, entity in ipairs(entities) do
    local values = values_of(entity, names)
    if values then
      local id = join(values)
      if not seen[id] then seen[id], wanted[#wanted + 1] = true, values end
    end
  end
  return wanted
end

local function fetch(uow, expression, class)
  local entities = {}
  for tuple in uow:connection():query(expression):rows() do
    entities[#entities + 1] = uow:attach(class, tuple)
  end
  return entities
end

local function by_values(entities, names)
  local groups = {}
  for _, entity in ipairs(entities) do
    local values = values_of(entity, names)
    if values then
      local id = join(values)
      local group = groups[id]
      if not group then group = {}; groups[id] = group end
      group[#group + 1] = entity
    end
  end
  return groups
end

local function assign(uow, entity, association, value)
  entity[association.name] = value
  uow:_mark_loaded(entity, association.name)
end

local function load_one(uow, entities, association)
  local target = association.target
  local kind = association.kind
  if kind == "many_to_many" then
    local through = association.through
    local wanted = wanted_of(entities, association.source)
    local links = {}
    if #wanted > 0 then
      local relation = through.relation
      local expression = query.from(relation):selection(matching(function(name) return relation[name] end,
        through.source_key, wanted))
      local meta = of(core.class_of(entities[1]) --[[@as table]])
      for tuple in uow:connection():query(expression):rows() do
        local link = {}
        for _, list in ipairs({ through.source_key, through.target_key }) do
          for _, name in ipairs(list) do link[name] = meta:decode_link(through, name, tuple[name]) end
        end
        links[#links + 1] = link
      end
    end
    local keys, seen = {}, {}
    for _, link in ipairs(links) do
      local values = values_of(link, through.target_key)
      if values and not seen[join(values)] then seen[join(values)], keys[#keys + 1] = true, values end
    end
    local found = {}
    if #keys > 0 then
      found = fetch(uow, query.from(target.relation):selection(matching(function(name) return target:attribute(name) end,
        target.key_names, keys)), target.class)
    end
    local targets = {}
    for _, entity in ipairs(found) do targets[join(target:key_of(entity))] = entity end
    local owners = {}
    for _, link in ipairs(links) do
      local owner = values_of(link, through.source_key)
      local linked = values_of(link, through.target_key)
      if owner and linked and targets[join(linked)] then
        local id = join(owner)
        owners[id] = owners[id] or {}
        owners[id][#owners[id] + 1] = targets[join(linked)]
      end
    end
    for _, entity in ipairs(entities) do
      local values = values_of(entity, association.source)
      assign(uow, entity, association, values and owners[join(values)] or {})
    end
    return found
  end
  -- belongs_to: the foreign key is in `source`, compared to the key of the target; has_*: the other way round.
  local entity_names, target_names = association.source, association.target_names
  local wanted = wanted_of(entities, entity_names)
  local found = {}
  if #wanted > 0 then
    found = fetch(uow, query.from(target.relation):selection(matching(function(name) return target:attribute(name) end,
      target_names, wanted)), target.class)
  end
  local groups = by_values(found, target_names)
  for _, entity in ipairs(entities) do
    local values = values_of(entity, entity_names)
    local group = values and groups[join(values)] or {}
    if kind == "has_many" then assign(uow, entity, association, group) else assign(uow, entity, association, group[1]) end
  end
  return found
end

local function split(path)
  local head, rest = path:match("^([^.]+)%.(.+)$")
  return head or path, rest
end

--- Loads the associations named in `paths` (`"orders"`, or `"orders.items"` for a nested one) for entities of one
--- class, with one query per association and level. Raises `hecate.core.ArgumentError` for a name that is not an
--- association of the class, for entities of several classes, or for more than 64 paths or 4 levels.
--- Complexity: time O(p * n + m * k), space O(n + m)
--- p number of association paths, counted by level
--- n number of entities of a level
--- m number of tuples read
--- k number of key attributes
---@async
---@param uow hecate.orm.UnitOfWork
---@param entities table[]  instances of one entity class
---@param paths string[]
local function load(uow, entities, paths)
  if #entities == 0 then return end
  local class = core.class_of(entities[1])
  if class == nil then error(core.ArgumentError("orm: expects instances of an entity class"), 3) end
  for _, entity in ipairs(entities) do
    if core.class_of(entity) ~= class then
      error(core.ArgumentError("orm: one load takes the entities of one class"), 3)
    end
  end
  local meta = of(class)
  local nested = {}
  local order = {}
  if #paths > MAX_PATHS then
    error(core.ArgumentError(("orm: at most %d association paths per load"):format(MAX_PATHS)), 3)
  end
  for _, path in ipairs(paths) do
    if type(path) ~= "string" then error(core.ArgumentError("orm: `with` expects association names (strings)"), 3) end
    local _, dots = path:gsub("%.", "")
    if dots + 1 > MAX_PATH_DEPTH then
      error(core.ArgumentError(("orm: an association path nests at most %d levels"):format(MAX_PATH_DEPTH)), 3)
    end
    local head, rest = split(path)
    if nested[head] == nil then nested[head], order[#order + 1] = {}, head end
    if rest then nested[head][#nested[head] + 1] = rest end
  end
  for _, name in ipairs(order) do
    local association = meta:association(name)
    local found = load_one(uow, entities, association)
    if #nested[name] > 0 then load(uow, found, nested[name]) end
  end
end

return { load = load }
