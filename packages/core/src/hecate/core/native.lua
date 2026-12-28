-- Loading of native modules built on `mlua` (OQ-162, OQ-163).
-- A native module of that kind keeps a pointer to the Lua thread that first loaded it and reads it
-- again when it raises an error of its own; if that thread was a coroutine that the collector freed,
-- the process crashes. `require_native` therefore loads such a module on a thread that this module
-- keeps for the life of the process.
global <const> coroutine, package, require, error, type, assert, pcall, string

--- Threads on which native modules were loaded; never emptied, so that no collection frees them.
---@type thread[]
local loaders = {}

--- Native module loading.
---@class hecate.core.native
local M = {}

--- The suffix of the second build of a native module that a Linux binary rock holds, for musl (Alpine). LuaRocks names a
--- binary rock after the operating system and the processor only (`linux-x86_64`), so the glibc build and the musl build
--- cannot be two rocks: the rock holds both, `<name>.so` and `<name>_musl.so`, and the loader chooses (OQ-166).
M.MUSL_SUFFIX = "_musl"

--- `require`, then, when that raises, the musl variant of the module if the rock holds one. The plain module is tried first:
--- on a system with the libc it was built for it loads, and the variant is not even looked for. What the plain `require`
--- raised is raised again when there is no variant or when it cannot be loaded either.
---@param name string
---@return any module
local function require_with_variant(name)
  local ok, result = pcall(require, name)
  if ok then return result end
  local file = package.searchpath(name .. M.MUSL_SUFFIX, package.cpath)
  if file then
    -- The entry point is the one of the plain name (`luaopen_hecate_net_tls_native`): the variant is the same module.
    local symbol = "luaopen_" .. string.gsub(name, "%.", "_")
    local opened = package.loadlib(file, symbol)
    if opened then
      local module = opened(name, file)
      if module == nil then module = true end
      package.loaded[name] = module
      return module
    end
  end
  error(result, 0)
end

--- Loads the native module `name` like `require` does, on a thread kept for the life of the process.
--- A module that is already loaded is returned as it is. What `require` raises (the module is not
--- built, or its loading failed) is raised again unchanged, so a caller may `pcall` it. When the plain module cannot be
--- loaded and a file `<name>_musl` exists on `package.cpath`, that file is loaded instead: the musl build of a Linux binary rock.
--- The work of the loader and of the file system is not counted. The thread that loaded a module is kept for the life
--- of the process.
--- Complexity: time O(n) amortised, space O(1)
--- n length of `name`
---@param name string  module name, for example `"hecate.net.tls_native"`
---@return any module
function M.require_native(name)
  if type(name) ~= "string" then error("require_native: the module name must be a string", 2) end
  local loaded = package.loaded[name]
  if loaded ~= nil then return loaded end
  local thread = coroutine.create(function() return require_with_variant(name) end)
  loaders[#loaders + 1] = thread
  local ok, result = coroutine.resume(thread)
  if not ok then
    loaders[#loaders] = nil -- nothing was loaded: no reason to keep the thread
    error(result, 0)
  end
  return result
end

return M
