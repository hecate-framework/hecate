-- Introspection used by the container, the kernel, the ORM and the documentation
-- generator (object-model.md, requirement 6).
global <const> type, ipairs, getmetatable, rawequal, table, require

local registry = require("hecate.core.internal.registry")
local raise = require("hecate.core.internal.raise")
local interface_module = require("hecate.core.interface")
local trait_module = require("hecate.core.trait")

-- Documented on `hecate.core` (module class completed here so that the LuaLS export lists the
-- functions; coding-standards.md, "Annotations for the reference").

---@class hecate.core
local introspection = {}

--- Returns true when `value` is a class created with `core.class`.
--- Complexity: time O(1), space O(1)
---@param value any  the value to test
---@return boolean result  `true` for a class
function introspection.is_class(value)
  return type(value) == "table" and registry.classes[value] ~= nil
end

--- Returns true when `value` is a value class (declared with `core.value_class`, or a subclass of one):
--- its instances are frozen and `core.instantiate_value` accepts it.
--- Complexity: time O(1), space O(1)
---@param value any  the value to test
---@return boolean result  `true` for a value class
function introspection.is_value_class(value)
  local record = type(value) == "table" and registry.classes[value] or nil
  return record ~= nil and record.freeze ~= nil
end

--- Returns true when `value` is a trait created with `core.trait`.
--- Complexity: time O(1), space O(1)
---@param value any  the value to test
---@return boolean result  `true` for a trait
function introspection.is_trait(value)
  return type(value) == "table" and registry.traits[value] ~= nil
end

--- Returns true when `value` is an interface created with `core.interface`.
--- Complexity: time O(1), space O(1)
---@param value any  the value to test
---@return boolean result  `true` for an interface
function introspection.is_interface(value)
  return type(value) == "table" and registry.interfaces[value] ~= nil
end

--- Returns true when `value` is an enumeration created with `core.enumeration`.
--- Complexity: time O(1), space O(1)
---@param value any  the value to test
---@return boolean result  `true` for an enumeration
function introspection.is_enumeration(value)
  return type(value) == "table" and registry.enumerations[value] ~= nil
end

--- Returns true when the class has been finalised.
---
--- Raises `hecate.core.ArgumentError` if `class` is not a class.
--- Complexity: time O(1), space O(1)
---@param class any  a class created with `core.class`
---@return boolean result  `true` once `core.finalise` has run on the class
function introspection.is_finalised(class)
  local record = registry.classes[class]
  if record == nil then raise.argument("is_finalised expects a class") end
  ---@cast record -?
  return record.finalised
end

--- Returns the class of an object, or nil when `value` is not an instance of a class.
--- Complexity: time O(1), space O(1)
---@param value any  the object
---@return table? class  the class, or `nil` when `value` is not an instance
function introspection.class_of(value)
  if type(value) ~= "table" then return nil end
  local metatable = getmetatable(value)
  if metatable == nil then return nil end
  if registry.classes[metatable] ~= nil then return metatable end
  return registry.frozen_metatables[metatable]
end

--- Returns the name of a class, trait, interface or enumeration, or of an instance's class.
---
--- Raises `hecate.core.ArgumentError` for any other value.
--- Complexity: time O(1), space O(1)
---@param value any  a class, trait, interface, enumeration or instance
---@return string name  the declared name
function introspection.name(value)
  if type(value) == "table" then
    local record = registry.classes[value] or registry.traits[value] or registry.interfaces[value]
      or registry.enumerations[value]
    if record then return record.name end
    local class = introspection.class_of(value)
    if class then return registry.classes[class].name end
  end
  raise.argument("name expects a class, trait, interface, enumeration or instance, got " .. type(value))
  return ""
end

--- Returns the superclass of a class, or nil for a root class.
---
--- Raises `hecate.core.ArgumentError` if `class` is not a class.
--- Complexity: time O(1), space O(1)
---@param class any  a class created with `core.class`
---@return any? superclass  the superclass, or `nil` for a root class
function introspection.superclass(class)
  local record = registry.classes[class]
  if record == nil then raise.argument("superclass expects a class") end
  ---@cast record -?
  return record.superclass
end

local function copy_list(list)
  local copy = {}
  for i, v in ipairs(list) do copy[i] = v end
  return copy
end

--- Returns the traits composed directly into a class, in declaration order (a copy).
---
--- Raises `hecate.core.ArgumentError` if `class` is not a class.
--- Complexity: time O(t + e), space O(t)
--- t number of traits composed directly into the class
--- e number of excluded and aliased names in those compositions
---@param class any  a class created with `core.class`
---@return table[] traits  the traits, a new list
function introspection.traits(class)
  local record = registry.classes[class]
  if record == nil then raise.argument("traits expects a class") end
  ---@cast record -?
  local list = {}
  for i, entry in ipairs(record.uses) do list[i] = trait_module.normalise("class", entry) end
  return list
end

--- Returns the interfaces a class declares directly, in declaration order (a copy).
---
--- Raises `hecate.core.ArgumentError` if `class` is not a class.
--- Complexity: time O(n), space O(n)
--- n number of interfaces the class declares directly
---@param class any  a class created with `core.class`
---@return table[] interfaces  the interfaces, a new list
function introspection.interfaces(class)
  local record = registry.classes[class]
  if record == nil then raise.argument("interfaces expects a class") end
  ---@cast record -?
  return copy_list(record.interfaces)
end

--- Returns true when `value` is an instance of `class` or of one of its subclasses. A `value` of
--- any type is accepted and gives false when it is not such an instance.
---
--- Raises `hecate.core.ArgumentError` if `class` is not a class.
--- Complexity: time O(n), space O(1)
--- n depth of the inheritance chain of the class of `value`
---@param value any  the object to test
---@param class any  a class created with `core.class`
---@return boolean result  `true` for an instance of `class` or of a subclass
function introspection.is_instance_of(value, class)
  if registry.classes[class] == nil then raise.argument("is_instance_of expects a class as its second argument") end
  local current = introspection.class_of(value)
  while current ~= nil do
    if rawequal(current, class) then return true end
    current = registry.classes[current].superclass
  end
  return false
end

--- Returns true when a class (or the class of an instance) conforms to an interface or
--- composes a trait, directly, through a superclass, or through composed traits and
--- extended interfaces.
---
--- Raises `hecate.core.ArgumentError` if `abstraction` is neither an interface nor a trait.
--- Complexity: time O(n), space O(1)
--- n interfaces or traits visited: those declared by the class and its superclasses and those reached by extension or composition (once per path), plus the excluded and aliased names of the trait uses
---@param subject any  a class or an instance
---@param abstraction any  an interface or a trait
---@return boolean result  `true` when `subject` implements or composes `abstraction`
function introspection.implements(subject, abstraction)
  local is_interface = registry.interfaces[abstraction] ~= nil
  if not is_interface and registry.traits[abstraction] == nil then
    raise.argument("implements expects an interface or a trait")
  end
  local current = registry.classes[subject] and subject or introspection.class_of(subject)
  while current ~= nil do
    local record = registry.classes[current]
    if is_interface then
      for _, declared in ipairs(record.interfaces) do
        if interface_module.conforms_to(declared, abstraction) then return true end
      end
    else
      for _, entry in ipairs(record.uses) do
        if trait_module.composes(trait_module.normalise("class", entry), abstraction) then return true end
      end
    end
    current = record.superclass
  end
  return false
end

--- Returns where a member of a finalised class comes from ("class A", "trait T"), or nil.
---
--- Raises `hecate.core.ArgumentError` if `class` is not a class.
--- Complexity: time O(1), space O(1)
---@param class any  a finalised class
---@param member string  the member name
---@return string? origin  the origin, or `nil` when the class has no such member
function introspection.origin(class, member)
  local record = registry.classes[class]
  if record == nil then raise.argument("origin expects a class") end
  ---@cast record -?
  return record.origins[member]
end

return introspection
