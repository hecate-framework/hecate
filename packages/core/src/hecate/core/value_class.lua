-- Value classes: instances are frozen after construction and compared structurally
-- (object-model.md, "Value objects and immutability").
--
-- Freezing without a cost on reads: after `init` returns, the fields move into a hidden
-- table and the instance becomes an empty proxy whose per-instance metatable has a plain
-- table `__index` (the fields table, which itself falls back to the class table). Reads
-- are table lookups only; no function runs on the read path. The price is paid once, at
-- construction (three tables per instance).
global <const> type, next, setmetatable, getmetatable, rawget, rawset, tostring, require

local registry = require("hecate.core.internal.registry")
local raise = require("hecate.core.internal.raise")
local class_module = require("hecate.core.class")
local table_create = require("hecate.core.compat").table_create

local classes = registry.classes
local frozen_fields = registry.frozen_fields
local frozen_metatables = registry.frozen_metatables

-- Documented on `hecate.core` (module class completed here so that the LuaLS export lists the
-- function; coding-standards.md, "Annotations for the reference").

---@class hecate.core
local M = {}

-- Metamethod keys that are never copied into a per-instance metatable.
local NOT_COPIED = { __index = true, __newindex = true, __pairs = true }

local function class_of(object)
  local metatable = getmetatable(object)
  return frozen_metatables[metatable]
end

--- Default `__eq` of value classes: same class and equal fields, compared with `==`
--- so that nested value objects compare structurally too.
local function structural_equality(a, b)
  local class = class_of(a)
  if class == nil or class ~= class_of(b) then return false end
  local fields_a, fields_b = frozen_fields[a], frozen_fields[b]
  for key, value in next, fields_a do
    if fields_b[key] ~= value then return false end
  end
  for key in next, fields_b do
    if fields_a[key] == nil then return false end
  end
  return true
end

local function frozen_write(object, key)
  local class = class_of(object)
  raise.conformance(
    ("value object of class %s is immutable; cannot set field %s"):format(classes[class].name, tostring(key)),
    { class = classes[class].name, field = tostring(key) })
end

local function frozen_pairs(object) return next, frozen_fields[object], nil end

--- Hook run at finalisation: installs the structural `__eq` unless the class defines one,
--- and snapshots the metamethods copied into every instance metatable.
local function prepare(class, record)
  if rawget(class, "__eq") == nil then rawset(class, "__eq", structural_equality) end
  local template = {}
  for key, value in next, class do
    if type(key) == "string" and key:sub(1, 2) == "__" and not NOT_COPIED[key] then template[key] = value end
  end
  record.template = template
  local size = 3 -- __index, __newindex, __pairs
  for _ in next, template do size = size + 1 end
  record.metatable_size = size
  record.fields_metatable = { __index = class } -- hecate: raw-metatable value object fields
end

--- Hook run after `init`: moves the fields out of the instance and freezes it.
local function freeze(object, class, record)
  -- Pre-sizing this table, the metatable and (in class.lua) the instance from the last field count makes the
  -- construction of a Date or a Timestamp about 18 % faster (benchmarks/value.lua). Large counts are not remembered,
  -- so that one large instance does not over-allocate the next.
  local fields = table_create(0, record.fields_size)
  local size = 0
  for key, value in next, object do
    fields[key] = value
    size = size + 1
  end
  record.fields_size = size <= 8 and size or nil
  for key in next, fields do object[key] = nil end
  setmetatable(fields, record.fields_metatable) -- hecate: raw-metatable value object fields
  local metatable = table_create(0, record.metatable_size) -- hecate: raw-metatable value object
  for key, value in next, record.template do metatable[key] = value end
  metatable.__index = fields
  metatable.__newindex = frozen_write
  metatable.__pairs = frozen_pairs
  frozen_metatables[metatable] = class
  frozen_fields[object] = fields
  setmetatable(object, metatable) -- hecate: raw-metatable value object
end

--- Declares a value class: instances are immutable and compared by value. Same signature as
--- `core.class`; the class must be finalised.
---
--- Raises `hecate.core.ArgumentError` if `superclass` is not a value class.
--- Complexity: time O(n), space O(n)
--- n number of entries of `options`: traits (with their excluded and aliased names), interfaces and fallback names
---@param name string  class name, used in messages
---@param superclass? table  a value class
---@param options? hecate.core.ClassOptions  traits, interfaces and fallback of the class
---@return table class  the new, not yet finalised value class
function M.value_class(name, superclass, options)
  if superclass ~= nil and classes[superclass] ~= nil and classes[superclass].freeze == nil then
    raise.argument(("value class %s: superclass %s is not a value class"):format(
      tostring(name), classes[superclass].name))
  end
  local declared = class_module.class(name, superclass, options)
  local record = classes[declared]
  record.freeze = freeze
  record.prepare = prepare
  return declared
end

return { value_class = M.value_class }
