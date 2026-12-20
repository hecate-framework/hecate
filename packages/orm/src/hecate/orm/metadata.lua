-- Entity metadata: the declaration of the mapping next to the class (OQ-173), validated once and cached.
global <const> require, type, error, pairs, ipairs, next, table, tostring

local core = require("hecate.core")
local query = require("hecate.query")
local schema = require("hecate.schema")

--- The interface of a class that declares its mapping: a class-level `entity()` returning `orm.entity { ... }`.
---@class hecate.orm.Entity
local Entity = core.interface("Entity", { "entity" })

--- What `orm.entity` accepts.
---@class hecate.orm.EntityDeclaration
---@field relation string  the name of the relation (table) the entity is stored in
---@field database_schema? string
---@field attributes table<string, hecate.schema.Schema>  one entry per mapped field, named as the relation attribute
---@field key string[]  the attribute names of the primary key, at least one
---@field generated? string[]  attributes the database generates on insert (identity, default); never written by an insert

--- The validated mapping of a class to its relation.
---@class hecate.orm.Metadata
---@field class table  the entity class
---@field relation_name string
---@field relation hecate.query.Relation  the relation of `hecate.query`, to build queries over `attribute(name)`
---@field attribute_names string[]  sorted by name (a Lua table has no order)
---@field key_names string[]
---@field schemas table<string, hecate.schema.Schema>
local Metadata = core.class("Metadata")

local function refuse(message, context) error(core.ArgumentError("orm: " .. message, { context = context }), 0) end

local function names_list(value, what)
  if type(value) ~= "table" then refuse(what .. " must be a list of attribute names, got " .. type(value)) end
  local list = {}
  for index, name in ipairs(value) do
    if type(name) ~= "string" then refuse(("%s[%d] must be a string"):format(what, index)) end
    list[index] = name
  end
  for key in pairs(value) do
    if type(key) ~= "number" or key < 1 or key > #list then refuse(what .. " must be a sequence of attribute names") end
  end
  return list
end

--- Validates a declaration of an entity and returns it as written, for `orm.of` to read.
---
--- Raises `hecate.core.ArgumentError` when `relation` is not a non-empty string, `attributes` is empty or holds a value
--- that is not a schema, `key` is empty, names an unknown attribute or repeats one, or `generated` names an unknown one.
---@param declaration hecate.orm.EntityDeclaration
---@return hecate.orm.EntityDeclaration
local function entity(declaration)
  if type(declaration) ~= "table" then refuse("entity: expects a table, got " .. type(declaration)) end
  if type(declaration.relation) ~= "string" or declaration.relation == "" then
    refuse("entity: `relation` must be a non-empty string")
  end
  if type(declaration.attributes) ~= "table" or next(declaration.attributes) == nil then
    refuse("entity: `attributes` must be a non-empty table of schemas")
  end
  for name, value in pairs(declaration.attributes) do
    if type(name) ~= "string" then refuse("entity: attribute names must be strings") end
    if not schema.is_schema(value) then
      refuse(("entity: attribute %q must be a hecate.schema schema"):format(name), { attribute = name })
    end
  end
  local key = names_list(declaration.key, "entity: `key`")
  if #key == 0 then refuse("entity: `key` must name at least one attribute") end
  local seen = {}
  for _, name in ipairs(key) do
    if declaration.attributes[name] == nil then
      refuse(("entity: key attribute %q is not declared"):format(name), { attribute = name })
    end
    if seen[name] then refuse(("entity: key attribute %q is repeated"):format(name), { attribute = name }) end
    seen[name] = true
  end
  for _, name in ipairs(names_list(declaration.generated or {}, "entity: `generated`")) do
    if declaration.attributes[name] == nil then
      refuse(("entity: generated attribute %q is not declared"):format(name), { attribute = name })
    end
  end
  return declaration
end

---@param class table
---@param declaration hecate.orm.EntityDeclaration
function Metadata:init(class, declaration)
  self.class, self.relation_name = class, declaration.relation
  self.schemas, self.key_names = declaration.attributes, declaration.key
  local names = {}
  for name in pairs(declaration.attributes) do names[#names + 1] = name end
  table.sort(names)
  self.attribute_names = names
  self._generated = {}
  for _, name in ipairs(declaration.generated or {}) do self._generated[name] = true end
  self.relation = query.relation(declaration.relation, nil,
    declaration.database_schema and { database_schema = declaration.database_schema } or nil)
end

--- The reference to an attribute of the relation, for the builders of `hecate.query`.
---
--- Raises `hecate.core.ArgumentError` for a name the entity does not declare.
---@param name string
---@return hecate.query.Expression
function Metadata:attribute(name)
  if self.schemas[name] == nil then
    refuse(("%s has no attribute %q"):format(core.name(self.class), tostring(name)), { attribute = name })
  end
  return self.relation:attribute(name)
end

--- Whether the database generates the attribute on insert.
---@param name string
---@return boolean
function Metadata:is_generated(name) return self._generated[name] == true end

--- The key of an instance: the values of the key attributes, in the order of `key_names`.
---@param instance table
---@return any[]
function Metadata:key_of(instance)
  local key = {}
  for index, name in ipairs(self.key_names) do key[index] = instance[name] end
  return key
end

core.finalise(Metadata)

local cache = core.weak_table("k")

--- The metadata of an entity class, built from its class-level `entity()` at first use and cached.
---
--- Raises `hecate.core.ArgumentError` for a value that is not a class declaring `orm.Entity`.
---@param class table
---@return hecate.orm.Metadata
local function of(class)
  local cached = cache[class]
  if cached then return cached end
  if not (core.is_class(class) and core.implements(class, Entity)) then
    local name = core.is_class(class) and core.name(class) or ("not a class: " .. type(class))
    refuse(("of: %s does not declare the interface orm.Entity; use `implements = { orm.Entity }` and a class-level "
      .. "entity()"):format(name), { interface = "Entity" })
  end
  local metadata = Metadata(class, entity(class.entity()))
  cache[class] = metadata
  return metadata
end

return { Entity = Entity, entity = entity, of = of, Metadata = Metadata }
