-- Runs a chunk of Lua that describes data (`site.lua`, `hecate.project.lua`, a configuration file, a rockspec) with limits
-- on the work it may do: a count of instructions and growth of the memory of the process, both checked by a hook of the
-- coroutine that runs it. `hecate.core` stays dependency-free and does no I/O: the caller reads the file and loads the
-- text (with an empty environment); this module only bounds the run.
--
-- What this bounds: loops and recursion in Lua code (`while true do end`), and allocation that goes through Lua
-- instructions (a table filled in a loop, a string built by `..` in a loop). What it does not bound: one call into C that
-- allocates by itself, such as `("x"):rep(1e10)` (the string metatable stays reachable from any string, whatever the
-- environment), which no hook can interrupt. The callers close the other doors (an empty environment, no call at all for a
-- rockspec): this module is a guard against a mistake and against runaway loops, not a security boundary against a
-- hostile file, which is code of the project and runs with its privileges (ADR 0009).
global <const> coroutine, debug, collectgarbage, error, tostring, type

---@class hecate.core.sandbox
local M = {}

--- The default limits: instructions (a file of a few hundred lines needs a few thousand).
M.INSTRUCTIONS = 1000000
--- The default limit on the growth of memory, in kilobytes.
M.KILOBYTES = 16 * 1024

local STEP = 1000 -- instructions between two checks of the hook

--- Runs `chunk` (a function) in a coroutine with the limits. Returns `true` and what it returns, or `false` and the
--- message of the error (`instruction limit`, `memory limit`, or the error of the chunk). Calls `chunk` once; its
--- work, bounded by the limits, is not counted, and the hook adds a constant cost every 1000 instructions of it.
--- Complexity: time O(1), space O(1)
---@param chunk function
---@param limits? { instructions?: integer, kilobytes?: integer }
---@return boolean ok
---@return any result
function M.run(chunk, limits)
  limits = limits or {}
  local instructions = limits.instructions or M.INSTRUCTIONS
  local kilobytes = limits.kilobytes or M.KILOBYTES
  local thread = coroutine.create(chunk)
  local baseline = collectgarbage("count")
  local steps = 0
  debug.sethook(thread, function()
    steps = steps + 1
    if steps * STEP > instructions then error("instruction limit", 0) end
    if collectgarbage("count") - baseline > kilobytes then error("memory limit", 0) end
  end, "", STEP)
  local ok, result = coroutine.resume(thread)
  if ok and coroutine.status(thread) ~= "dead" then return false, "the chunk yielded" end
  if not ok and type(result) ~= "string" then result = tostring(result) end
  return ok, result
end

return M
