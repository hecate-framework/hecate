-- Traits: reusable sets of methods composed flatly, with explicit conflict resolution
-- (Schärli, Ducasse, Nierstrasz, Black 2003, section 3: composition operators sum,
-- exclusion and aliasing; section 3 also fixes the precedence class > trait).
global <const> type, tostring, pairs, ipairs, setmetatable, rawequal, table, require

local registry = require("hecate.core.internal.registry")
local raise = require("hecate.core.internal.raise")
local validate = require("hecate.core.internal.validate")

-- Documented on `hecate.core` (module class completed here so that the LuaLS export lists the
-- function; coding-standards.md, "Annotations for the reference").

---@class hecate.core
local M = {}

local trait_metatable = { -- hecate: raw-metatable opaque handle
  __tostring = function(self) return "trait " .. registry.traits[self].name end,
  __newindex = function(self)
    raise.conformance(("trait %s is immutable"):format(registry.traits[self].name))
  end,
  __call = function(self)
    raise.conformance(("trait %s cannot be instantiated"):format(registry.traits[self].name))
  end,
}

--- A trait composed into a class, with the members it excludes or renames.
---@class hecate.core.TraitUse
---@field [1] table  the trait
---@field exclude? string[]  names removed from the trait (Schärli et al. 2003, exclusion)
---@field alias? table<string, string>  additional names for methods (aliasing)

--- Normalises one entry of a `traits` list: a trait, or a table `{ trait, exclude=, alias= }`.
---@param owner string  description of the composing element, for messages
---@param entry table
---@return table trait
---@return table<string, boolean> exclude
---@return table<string, string> alias
local function normalise(owner, entry)
  local handle, exclude, alias = entry, {}, {}
  if registry.traits[entry] == nil and type(entry) == "table" and entry[1] ~= nil then
    handle = entry[1]
    if entry.exclude ~= nil then
      if not validate.is_sequence(entry.exclude) then
        raise.argument(owner .. ": exclude must be a list of method names")
      end
      for _, name in ipairs(entry.exclude) do
        if type(name) ~= "string" or name == "" then
          raise.argument(owner .. ": exclude must be a list of method names")
        end
        exclude[name] = true
      end
    end
    if entry.alias ~= nil then
      if type(entry.alias) ~= "table" then
        raise.argument(owner .. ": alias must map method names to new names")
      end
      for original, new_name in pairs(entry.alias) do
        if type(original) ~= "string" or original == "" or type(new_name) ~= "string" or new_name == "" then
          raise.argument(owner .. ": alias must map method names to new names")
        end
      end
      alias = entry.alias
    end
  end
  if registry.traits[handle] == nil then
    raise.argument(owner .. ": traits must be traits created with core.trait")
  end
  return handle, exclude, alias
end

--- Computes the methods contributed by a list of trait uses.
--- Returns the contributions (name -> { fn, origin }), the list of conflicts and the
--- list of problems with exclusions and aliases.
---@param own table<string, any>  members the composing element defines itself (they win)
---@param uses table[]
---@param owner string
---@return table<string, { fn: function, origin: string }> contributions
---@return table[] conflicts
---@return string[] problems
local function compose(own, uses, owner)
  local contributions, conflicts, problems = {}, {}, {}
  for _, entry in ipairs(uses) do
    local handle, exclude, alias = normalise(owner, entry)
    local record = registry.traits[handle]
    local provided = {}
    for name, fn in pairs(record.methods) do
      provided[name] = { fn = fn, origin = record.origins[name] }
    end
    for name in pairs(exclude) do
      if provided[name] == nil then
        problems[#problems + 1] = ("%s excludes %s, which trait %s does not provide"):format(owner, name, record.name)
      else
        provided[name] = nil
      end
    end
    local originals = {}
    for original in pairs(alias) do originals[#originals + 1] = original end
    table.sort(originals) -- messages do not depend on the order of `pairs`
    for _, original in ipairs(originals) do
      local new_name = alias[original]
      local source = record.methods[original]
      local existing = provided[new_name]
      if source == nil then
        problems[#problems + 1] = ("%s aliases %s, which trait %s does not provide"):format(owner, original, record.name)
      elseif existing ~= nil and existing.fn ~= source then
        -- An alias must not silently replace a method of the same trait (Schärli et al. 2003,
        -- section 3: aliasing adds a name; a name clash is a conflict to resolve explicitly).
        problems[#problems + 1] = ("%s aliases %s as %s, but trait %s already provides %s; exclude it or choose another alias"):format(
          owner, original, new_name, record.name, new_name)
      else
        provided[new_name] = { fn = source, origin = record.origins[original] }
      end
    end
    for name, item in pairs(provided) do
      if own[name] == nil then
        local previous = contributions[name]
        if previous == nil then
          contributions[name] = item
        elseif previous.fn ~= item.fn then
          conflicts[#conflicts + 1] = { member = name, first = previous.origin, second = item.origin }
        end
      end
    end
  end
  table.sort(conflicts, function(a, b) return a.member < b.member end)
  return contributions, conflicts, problems
end

--- Options of `core.trait`.
---@class hecate.core.TraitOptions
---@field traits? (table|hecate.core.TraitUse)[]  traits composed into this one
---@field requires? string[]  methods the composing class must provide

--- Declares a trait. Composition of other traits is resolved at declaration time.
---
--- Raises `hecate.core.ArgumentError` if `name` is not a non-empty string, `methods` is not a table or an `exclude` or `alias`
--- has the wrong shape,
--- and `hecate.core.ConformanceError` if the composed traits conflict.
--- Complexity: time O(n log n), space O(n)
--- n number of methods, aliases, excluded names and required names of the declaration and of the traits it composes
---@param name string  trait name, used in messages
---@param methods table<string, function>  the methods the trait provides
---@param options? hecate.core.TraitOptions  composed traits and required methods
---@return table trait  the new trait
function M.trait(name, methods, options)
  validate.name("trait", name)
  if type(methods) ~= "table" then raise.argument("trait " .. name .. ": methods must be a table") end
  options = options or {}
  local owner = "trait " .. name
  local record = { name = name, methods = {}, origins = {}, requires = {}, uses = {} }
  for method, fn in pairs(methods) do
    if type(method) ~= "string" or type(fn) ~= "function" then
      raise.argument(("%s: members must be named functions, got %s = %s"):format(owner, tostring(method), type(fn)))
    end
    record.methods[method] = fn
    record.origins[method] = "trait " .. name
  end
  local contributions, conflicts, problems = compose(record.methods, options.traits or {}, owner)
  for _, c in ipairs(conflicts) do
    problems[#problems + 1] = ("%s: conflicting method %s provided by %s and %s"):format(owner, c.member, c.first, c.second)
  end
  if #problems > 0 then
    raise.conformance(table.concat(problems, "; "), { trait = name, conflicts = conflicts })
  end
  for method, item in pairs(contributions) do
    record.methods[method] = item.fn
    record.origins[method] = item.origin
  end
  for _, entry in ipairs(options.traits or {}) do
    local handle = normalise(owner, entry)
    record.uses[#record.uses + 1] = handle
  end
  -- Requirements: declared ones plus those of composed traits, minus what is provided.
  local seen = {}
  local function require_method(method, origin)
    if record.methods[method] == nil and not seen[method] then
      seen[method] = true
      record.requires[#record.requires + 1] = { member = method, origin = origin }
    end
  end
  for _, method in ipairs(options.requires or {}) do require_method(method, name) end
  for _, handle in ipairs(record.uses) do
    for _, req in ipairs(registry.traits[handle].requires) do require_method(req.member, req.origin) end
  end
  local handle = setmetatable({}, trait_metatable) -- hecate: raw-metatable opaque handle
  registry.traits[handle] = record
  return handle
end

--- Returns true when `candidate` is `target` or composes it, directly or transitively.
---@param candidate table
---@param target table
---@return boolean
local function composes(candidate, target)
  if rawequal(candidate, target) then return true end
  for _, used in ipairs(registry.traits[candidate].uses) do
    if composes(used, target) then return true end
  end
  return false
end

return { trait = M.trait, compose = compose, normalise = normalise, composes = composes }
