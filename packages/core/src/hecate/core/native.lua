-- Loading of native modules built on `mlua` (OQ-162, OQ-163).
-- A native module of that kind keeps a pointer to the Lua thread that first loaded it and reads it
-- again when it raises an error of its own; if that thread was a coroutine that the collector freed,
-- the process crashes. `require_native` therefore loads such a module on a thread that this module
-- keeps for the life of the process.
global <const> coroutine, package, require, error, type, assert

--- Threads on which native modules were loaded; never emptied, so that no collection frees them.
---@type thread[]
local loaders = {}

--- Native module loading.
---@class hecate.core.native
local M = {}

--- Loads the native module `name` like `require` does, on a thread kept for the life of the process.
--- A module that is already loaded is returned as it is. What `require` raises (the module is not
--- built, or its loading failed) is raised again unchanged, so a caller may `pcall` it.
---@param name string  module name, for example `"hecate.net.tls_native"`
---@return any module
function M.require_native(name)
  if type(name) ~= "string" then error("require_native: the module name must be a string", 2) end
  local loaded = package.loaded[name]
  if loaded ~= nil then return loaded end
  local thread = coroutine.create(function() return require(name) end)
  loaders[#loaders + 1] = thread
  local ok, result = coroutine.resume(thread)
  if not ok then
    loaders[#loaders] = nil -- nothing was loaded: no reason to keep the thread
    error(result, 0)
  end
  return result
end

return M
