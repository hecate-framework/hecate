-- The attribute namespace of a relation (`query.relation`): a proxy table that answers every attribute name. It is the only
-- place of the package that sets a metatable by hand (OQ-48, exemption of `check-boundaries`; OQ-183 point 5): a class of the object model cannot
-- do it, because the fallback of a class receives the class and a class has members (`init`, `__index`), so some attribute
-- names would be taken.
global <const> require, type, ipairs, error, setmetatable, tostring, table

local core = require("hecate.core")
local node = require("hecate.query.node")
local expression = require("hecate.query.expression")

local Attribute = expression.Attribute
local check_name, invalid_name = expression.check_name, expression.invalid_name

--- The most names an error message lists.
local LISTED <const> = 20

--- The builder of the attribute namespaces; used inside the package only.
---@class hecate.query.NamespaceBuilder
local M = {}

--- Builds the namespace of `tree` whose attributes are qualified by `qualifier`; `declared` is the list of names of a closed
--- namespace, `nil` for an open one. The namespace is registered (`node.register_namespace`) so that the package finds `tree`
--- from it; nothing the caller can read leads from the namespace to `tree`.
---
--- Reading a string key gives the attribute of that name (the same value every time; a name that is not valid, or not declared
--- by a closed namespace, raises `hecate.query.InvalidNameError`). Reading a key that is not a string gives `nil`: an attribute
--- name is always a string, and a debugger or a serialiser that probes an integer key must not fail. A write raises, and the
--- metatable is not readable (`__metatable`).
--- Complexity: time O(n), space O(n)
--- n number of declared attribute names (0 for an open namespace)
---@param qualifier string
---@param tree hecate.query.Node
---@param declared string[]?
---@param types? table<string, hecate.query.DataType>  the declared data types of attributes, by name
---@return hecate.query.RelationNamespace
function M.make(qualifier, tree, declared, types)
  local operation = "query.relation"
  local cache, order = {}, {}
  local function attribute(name)
    local found = Attribute({ qualifier = qualifier, name = name })
    if types ~= nil then expression.attribute_types[found] = types[name] end
    cache[name] = found
    order[#order + 1] = name
    return found
  end
  if declared ~= nil then
    for _, name in ipairs(declared) do attribute(name) end
  end
  local metatable = { __metatable = false }
  function metatable.__index(_, key)
    if type(key) ~= "string" then return nil end
    local cached = cache[key]
    if cached ~= nil then return cached end
    check_name(operation, "attribute name", key)
    if declared ~= nil then
      local listed = {}
      for index = 1, #declared do
        if index > LISTED then listed[#listed + 1] = "..." break end
        listed[#listed + 1] = declared[index]
      end
      invalid_name(operation, "unknown_attribute", ("the relation %s declares no attribute %s (declared: %s)"):format(
        node.quote(qualifier, 32), node.quote(key, 32), table.concat(listed, ", ")), { value = key })
    end
    node.check_count(operation, #order + 1)
    return attribute(key)
  end
  function metatable.__newindex(_, key)
    error(core.ConformanceError(("%s: a relation namespace is read-only, %s cannot be set"):format(operation, node.show(key))), 2)
  end
  function metatable.__pairs()
    local position = 0
    return function()
      position = position + 1
      local name = order[position]
      if name ~= nil then return name, cache[name] end
      return nil
    end
  end
  function metatable.__tostring() return tostring(tree) end
  local proxy = setmetatable({}, metatable)
  node.register_namespace(proxy, tree)
  return proxy
end

return M
