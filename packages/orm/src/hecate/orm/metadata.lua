-- Entity metadata: the declaration of the mapping next to the class (OQ-173), validated once and cached.
global <const> require, type, error, pairs, ipairs, next, math, table, tostring, tonumber, pcall

local core = require("hecate.core")
local query = require("hecate.query")
local schema = require("hecate.schema")
local sql = require("hecate.sql")

--- Shows a name in an error message, bounded (OQ-111): a string is quoted, cut at 32 bytes and its control characters
--- escaped; a number or a boolean is written with `tostring`; anything else is shown as its type, never through the
--- `__tostring` of a caller's object.
---@param value any
---@return string
local function show(value)
  local kind = type(value)
  if kind == "string" then
    local cut = #value > 32
    local text = (cut and value:sub(1, 32) or value):gsub('[%c\127"\\\\]', function(char)
      return ("\\x%02X"):format(char:byte())
    end)
    return '"' .. text .. (cut and "..." or "") .. '"'
  end
  if kind == "number" or kind == "boolean" or kind == "nil" then return tostring(value) end
  return kind
end

---@type fun(class: table): hecate.orm.Metadata
local M_of -- `of`, defined below, used to resolve the targets of the associations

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
---@field associations? table<string, hecate.orm.AssociationDeclaration>  the associations to other entities, by name
--- The data type of each attribute that is not a number or a string: `query.definition.types.boolean`, `date`,
--- `timestamp`, `timestamp_with_time_zone`, `decimal(p, s)`, `uuid` or `array(element)` (PostgreSQL only). Such an attribute
--- holds a boolean, `sql.Date`, `sql.Timestamp`, `sql.Decimal`, `sql.Uuid` or a list.
---@field types? table<string, hecate.query.DataType>

--- The declaration of one association. `target` is an entity class, or a function returning it (to declare two
--- entities that refer to each other).
---
--- `belongs_to`: `foreign_key` names attributes of this entity that hold the key of the target.
--- `has_one` and `has_many`: `foreign_key` names attributes of the target that hold the key of this entity.
--- `many_to_many`: `through` names a relation of its own that holds both foreign keys.
---@class hecate.orm.AssociationDeclaration
---@field kind "belongs_to"|"has_one"|"has_many"|"many_to_many"
---@field target table|fun(): table
---@field foreign_key? string[]  required for every kind but `many_to_many`
---@field through? hecate.orm.ThroughDeclaration  required for `many_to_many`

--- The relation that links two entities of a `many_to_many` association.
---@class hecate.orm.ThroughDeclaration
---@field relation string
---@field database_schema? string
---@field source_key string[]  attributes of the relation that hold the key of this entity
---@field target_key string[]  attributes of the relation that hold the key of the target

--- An association once checked against its target.
---@class hecate.orm.Association
---@field name string
---@field kind "belongs_to"|"has_one"|"has_many"|"many_to_many"
---@field target hecate.orm.Metadata
---@field source string[]  `belongs_to`: foreign key attributes of this entity; the others: key attributes of this entity
---@field target_names string[]  the attributes of the target compared to `source` (not used by `many_to_many`)
---@field through? { relation: hecate.query.RelationNamespace, source_key: string[], target_key: string[], types: table<string, hecate.query.DataType> }

--- The validated mapping of a class to its relation.
---@class hecate.orm.Metadata
---@field class table  the entity class
---@field relation_name string
---@field relation hecate.query.RelationNamespace  the relation of `hecate.query`, to build queries over `attribute(name)`
---@field attribute_names string[]  sorted by name (a Lua table has no order)
---@field key_names string[]
---@field schemas table<string, hecate.schema.Schema>
---@field association_names string[]  sorted by name
---@field types table<string, hecate.query.DataType>  the declared data types, by attribute name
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

-- The kinds of data type an attribute declares, and the class of `hecate.sql` that holds a value of each (a boolean is a
-- Lua boolean, an array a plain list).
local TYPED <const> = {
  boolean_type = true, date_type = sql.Date, timestamp_type = sql.Timestamp, decimal_type = sql.Decimal, uuid_type = sql.Uuid, array_type = true,
}

local KINDS <const> = { belongs_to = true, has_one = true, has_many = true, many_to_many = true }

local function validate_association(declaration, name, association)
  local where = ("entity: association %q"):format(name)
  if type(association) ~= "table" or not KINDS[association.kind] then
    refuse(where .. ": `kind` must be belongs_to, has_one, has_many or many_to_many", { association = name })
  end
  local target = association.target
  if not (core.is_class(target) or type(target) == "function") then
    refuse(where .. ": `target` must be an entity class or a function returning one", { association = name })
  end
  if association.kind == "many_to_many" then
    local through = association.through
    if type(through) ~= "table" or type(through.relation) ~= "string" or through.relation == "" then
      refuse(where .. ": `through.relation` must be a non-empty string", { association = name })
    end
    if #names_list(through.source_key, where .. ": `through.source_key`") == 0
      or #names_list(through.target_key, where .. ": `through.target_key`") == 0 then
      refuse(where .. ": `through.source_key` and `through.target_key` must name at least one attribute",
        { association = name })
    end
    return
  end
  local foreign = names_list(association.foreign_key, where .. ": `foreign_key`")
  if #foreign == 0 then refuse(where .. ": `foreign_key` must name at least one attribute", { association = name }) end
  if association.kind == "belongs_to" then
    for _, attribute in ipairs(foreign) do
      if declaration.attributes[attribute] == nil then
        refuse(("%s: foreign key attribute %q is not declared"):format(where, attribute), { association = name })
      end
    end
  end
end

--- Validates a declaration of an entity and returns it as written, for `orm.of` to read.
---
--- Raises `hecate.core.ArgumentError` when `relation` is not a non-empty string, `attributes` is empty or holds a value
--- that is not a schema, `key` is empty, names an unknown attribute or repeats one, `generated` names an unknown one, or
--- an association is badly declared.
--- Complexity: time O(a + s), space O(a + s)
--- a number of declared attribute names (attributes, key, generated, foreign keys)
--- s number of associations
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
  local types = declaration.types
  if types ~= nil then
    if type(types) ~= "table" then refuse("entity: `types` must be a table of data types by attribute name") end
    for name, value in pairs(types) do
      if declaration.attributes[name] == nil then
        refuse(("entity: `types` names %s, which is not a declared attribute"):format(show(name)), { attribute = show(name) })
      end
      if not core.is_instance_of(value, query.DataType) or not TYPED[value.kind] then
        refuse(("entity: the type of attribute %q must be boolean, date, timestamp, decimal, uuid or array (a number "
          .. "or a string needs none)"):format(name), { attribute = name })
      end
    end
  end
  local associations = declaration.associations
  if associations ~= nil then
    if type(associations) ~= "table" then refuse("entity: `associations` must be a table") end
    for name, association in pairs(associations) do
      if type(name) ~= "string" then refuse("entity: association names must be strings") end
      if declaration.attributes[name] ~= nil then
        refuse(("entity: association %q has the name of an attribute"):format(name), { association = name })
      end
      validate_association(declaration, name, association)
    end
  end
  return declaration
end

--- Builds the metadata of `class` from a validated declaration; `orm.of` is the way to get one.
---
--- Raises `hecate.query.InvalidNameError` for a relation or attribute name that `query` refuses.
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes
--- s number of associations
---@param class table
---@param declaration hecate.orm.EntityDeclaration
function Metadata:init(class, declaration)
  self.class, self.relation_name = class, declaration.relation
  self.schemas, self.key_names = declaration.attributes, declaration.key
  local names = {}
  for name in pairs(declaration.attributes) do names[#names + 1] = name end
  table.sort(names)
  self.attribute_names = names
  self.association_names = {}
  for name in pairs(declaration.associations or {}) do self.association_names[#self.association_names + 1] = name end
  table.sort(self.association_names)
  self._associations, self._resolved = declaration.associations or {}, {}
  self._generated = {}
  for _, name in ipairs(declaration.generated or {}) do self._generated[name] = true end
  self.types = {}
  for name, value in pairs(declaration.types or {}) do self.types[name] = value end
  self.relation = query.relation(declaration.relation,
    { database_schema = declaration.database_schema, attribute_names = names, attribute_types = self.types })
end

--- A value read from the database as its declared type: a driver that has the type gives it already, the others give text
--- or a number (SQLite, and a boolean of MySQL or MariaDB) from which the value is built.
local function decode(declared, value)
  if value == nil or value == sql.NULL then return nil end
  if declared == nil then return value end
  local kind = declared.kind
  if kind == "boolean_type" then
    if type(value) == "boolean" then return value end
    -- only the integers 0 and 1, which a database without the type holds: nothing else stands for a truth value
    if math.type(value) == "integer" and (value == 0 or value == 1) then return value == 1 end
    error("the database returned a value that is not a boolean, 0 or 1", 0)
  end
  if kind == "array_type" then
    if type(value) == "table" and core.class_of(value) == nil then return value end
    error("arrays exist only in PostgreSQL", 0)
  end
  local class = TYPED[kind]
  if core.is_instance_of(value, class) then return value end
  if kind == "decimal_type" then
    local scale = declared.scale
    if math.type(value) == "integer" then
      return sql.Decimal(scale > 0 and ("%d.%s"):format(value, ("0"):rep(scale)) or tostring(value))
    end
    if type(value) == "number" then
      -- a float holds 15 significant digits exactly: beyond, or with more digits than the scale, refused, never rounded
      local text = ("%%.%df"):format(scale):format(value)
      local digits = text:gsub("[-.]", ""):gsub("^0+", ""):gsub("0+$", "")
      if #digits > 15 or tonumber(text) ~= value then error("the database returned an inexact number", 0) end
      return sql.Decimal(text)
    end
    return sql.Decimal(value)
  end
  if type(value) ~= "string" then error("the database returned a value of another type", 0) end
  if kind == "uuid_type" then return sql.Uuid(value) end
  return class.parse(value)
end

--- The value of a tuple read from the database, as the declared type of the attribute; `nil` for NULL.
local function read(meta_name, types, name, value)
  local ok, result = pcall(decode, types[name], value)
  if not ok then
    -- the value is not repeated (OQ-111)
    local reason = type(result) == "string" and result or "the value cannot be read as this type"
    error(core.ArgumentError(("orm: attribute %s of %s, declared %s: %s"):format(name, meta_name, types[name].kind, reason),
      { context = { attribute = name } }), 0)
  end
  return result
end

--- The value to give `query` for `value`: NULL for `nil`, an `sql.Array` for a list of an array attribute. An attribute of
--- a declared type holds a value of that type.
local function bindable(meta_name, types, name, value)
  if value == nil or value == sql.NULL then return query.null end
  local declared = types[name]
  if declared == nil then
    if type(value) == "table" and core.class_of(value) == nil then
      refuse(("attribute %s of %s holds a table: declare its type in `types`"):format(name, meta_name), { attribute = name })
    end
    return value
  end
  if declared.kind == "boolean_type" then
    if type(value) == "boolean" then return value end
  elseif declared.kind == "array_type" then
    if core.is_instance_of(value, sql.Array) then return value end
    if type(value) == "table" and core.class_of(value) == nil then return sql.Array(value) end
  elseif core.is_instance_of(value, TYPED[declared.kind]) then
    return value
  end
  refuse(("attribute %s of %s is declared %s and holds a value of another type (%s)"):format(name, meta_name, declared.kind,
    type(value)), { attribute = name })
end

--- A value read from the database as the declared type of the attribute (`nil` for NULL): a boolean, `sql.Date`,
--- `sql.Timestamp`, `sql.Decimal`, `sql.Uuid` or a list.
---
--- Raises `hecate.core.ArgumentError` for a value that is not one of the type; the value is not repeated.
--- Complexity: time O(n), space O(n)
--- n length of the value
---@param name string
---@param value any
---@return any?
function Metadata:decode(name, value)
  -- the path of every attribute of every tuple read: an untyped one costs two comparisons
  if value == nil or value == sql.NULL then return nil end
  if self.types[name] == nil then return value end
  return read(core.name(self.class), self.types, name, value)
end

--- The value of the attribute as `hecate.query` takes it: `query.null` for `nil`, an `sql.Array` for the list of an array
--- attribute, any other value as it is.
---
--- Raises `hecate.core.ArgumentError` for a value that is not of the declared type, or a list without declared type.
--- Complexity: time O(n), space O(n)
--- n size of the value
---@param name string
---@param value any
---@return any
function Metadata:bindable(name, value)
  if value ~= nil and type(value) ~= "table" and self.types[name] == nil then return value end
  return bindable(core.name(self.class), self.types, name, value)
end

--- The value of a tuple of a link relation, as the type of the key it holds.
--- Complexity: time O(n), space O(n)
--- n length of the value
---@param through { relation: table, types: table<string, hecate.query.DataType> }
---@param name string
---@param value any
---@return any
function Metadata:decode_link(through, name, value) return read(core.name(self.class), through.types, name, value) end

--- The representation schema of the entity: an object schema of its mapped attributes, none of its associations (an
--- association loaded or not is never serialised implicitly, OQ-99). Use it as the class-level `schema()` of an
--- entity that implements `schema.Representable`, or extend it; `Schema:represent(entity)` then gives the plain values.
--- Complexity: time O(a log a), space O(a)
--- a number of attributes
---@return hecate.schema.Schema
function Metadata:representation()
  local properties = {}
  for name, attribute in pairs(self.schemas) do properties[name] = attribute end
  return schema.object(properties)
end

--- The reference to an attribute of the relation, for the builders of `hecate.query`.
---
--- Raises `hecate.core.ArgumentError` for a name the entity does not declare.
--- Complexity: time O(1), space O(1)
---@param name string
---@return hecate.query.Expression
function Metadata:attribute(name)
  if self.schemas[name] == nil then
    local shown = show(name)
    refuse(("%s has no attribute %s"):format(core.name(self.class), shown), { attribute = shown })
  end
  return self.relation[name]
end

-- The attribute names of a link relation: its two keys.
---@param through hecate.orm.ThroughDeclaration
---@return string[]
local function link_names(through)
  local names, seen = {}, {}
  for _, list in ipairs({ through.source_key, through.target_key }) do
    for _, name in ipairs(list) do
      if not seen[name] then seen[name], names[#names + 1] = true, name end
    end
  end
  return names
end

--- The association of this name, checked against its target at first use: the foreign key attributes of a `has_one` or
--- `has_many` must exist in the target, and the two keys of a `many_to_many` must have the length of the keys they hold.
---
--- Raises `hecate.core.ArgumentError` for an unknown name or a declaration that does not match its target.
--- The result is cached; the bound is that of the first call (it may also build the metadata of the target).
--- Complexity: time O(a log a), space O(a)
--- a number of attributes of the target and of the foreign keys
---@param name string
---@return hecate.orm.Association
function Metadata:association(name)
  local resolved = self._resolved[name]
  if resolved then return resolved end
  local declared = self._associations[name]
  if declared == nil then
    local shown = show(name)
    error(core.ArgumentError(("orm: %s has no association %s"):format(core.name(self.class), shown),
      { context = { association = shown } }), 0)
  end
  local target = declared.target
  if type(target) == "function" then target = target() end
  local target_meta = M_of(target)
  local where = ("%s.%s"):format(core.name(self.class), name)
  local association = { name = name, kind = declared.kind, target = target_meta }
  local function check_names(meta, list, what)
    for _, attribute in ipairs(list) do
      if meta.schemas[attribute] == nil then
        refuse(("%s: %s %q is not an attribute of %s"):format(where, what, attribute, core.name(meta.class)),
          { association = name })
      end
    end
  end
  -- a foreign key holds the values of the key it refers to: the same declared type, or the values never match
  local function check_types(meta, list, keys_meta, what)
    for index, attribute in ipairs(list) do
      if meta.types[attribute] ~= keys_meta.types[keys_meta.key_names[index]] then
        refuse(("%s: %s %q and the key it holds must declare the same type"):format(where, what, attribute),
          { association = name })
      end
    end
  end
  local function check_length(list, keys, what)
    if #list ~= #keys then
      refuse(("%s: %s has %d attribute(s) for a key of %d"):format(where, what, #list, #keys), { association = name })
    end
  end
  if declared.kind == "belongs_to" then
    association.source, association.target_names = declared.foreign_key, target_meta.key_names
    check_length(declared.foreign_key, target_meta.key_names, "`foreign_key`")
    check_types(self, declared.foreign_key, target_meta, "foreign key attribute")
  elseif declared.kind == "many_to_many" then
    local through = declared.through --[[@as hecate.orm.ThroughDeclaration]]
    association.source, association.target_names = self.key_names, target_meta.key_names
    check_length(through.source_key, self.key_names, "`through.source_key`")
    check_length(through.target_key, target_meta.key_names, "`through.target_key`")
    local types = {}
    for index, attribute in ipairs(through.source_key) do types[attribute] = self.types[self.key_names[index]] end
    for index, attribute in ipairs(through.target_key) do types[attribute] = target_meta.types[target_meta.key_names[index]] end
    association.through = {
      relation = query.relation(through.relation,
        { database_schema = through.database_schema, attribute_names = link_names(through), attribute_types = types }),
      source_key = through.source_key, target_key = through.target_key, types = types,
    }
  else
    association.source, association.target_names = self.key_names, declared.foreign_key
    check_names(target_meta, declared.foreign_key, "foreign key attribute")
    check_length(declared.foreign_key, self.key_names, "`foreign_key`")
    check_types(target_meta, declared.foreign_key, self, "foreign key attribute")
  end
  self._resolved[name] = association
  return association
end

--- Whether the database generates the attribute on insert.
--- Complexity: time O(1), space O(1)
---@param name string
---@return boolean
function Metadata:is_generated(name) return self._generated[name] == true end

--- The key of an instance: the values of the key attributes, in the order of `key_names`.
--- Complexity: time O(k), space O(k)
--- k number of key attributes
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
--- The bound is that of the first call for a class; later calls are O(1).
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes
--- s number of associations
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
M_of = of

--- The attribute references of the relation of an entity class, for the builders of `hecate.query`
--- (`orm.relation(Book).title:equals("Dune")`): a closed namespace, so that a name the entity does not declare raises
--- `hecate.query.InvalidNameError` when it is read. The same value at every call.
---
--- Raises `hecate.core.ArgumentError` for a value that is not a class declaring `orm.Entity`.
--- The bound is that of the first call for a class; later calls are O(1).
--- Complexity: time O(a log a + s log s), space O(a + s)
--- a number of attributes
--- s number of associations
---@param class table
---@return hecate.query.RelationNamespace
local function relation(class) return of(class).relation end

-- One text per value of a decimal: `1.5`, `01.50` and the `1.50` a database gives back are the same key.
local function canonical_decimal(text)
  local sign, whole, fraction = text:match("^(%-?)(%d+)%.?(%d*)$")
  whole, fraction = whole:gsub("^0+", ""), fraction:gsub("0+$", "")
  if whole == "" and fraction == "" then sign = "" end
  return sign .. whole .. "." .. fraction
end

-- The text that identifies a tuple of key values: each part is a type tag and a length before its text, so no value can
-- imitate the boundary of another (a string holding a NUL or a tag); a float is written exactly (`%a`).
--- Complexity: time O(n), space O(n)
--- n total length of the values written as text
---@param values any[]
---@return string
local function encode(values)
  local parts = {}
  for index, value in ipairs(values) do
    local text = math.type(value) == "float" and ("%a"):format(value) or tostring(value)
    if type(value) == "table" and core.is_instance_of(value, sql.Decimal) then text = canonical_decimal(text) end
    parts[index] = ("%s%d:%s"):format(type(value):sub(1, 1), #text, text)
  end
  return table.concat(parts)
end

return { Entity = Entity, entity = entity, of = of, relation = relation, Metadata = Metadata, encode = encode }
