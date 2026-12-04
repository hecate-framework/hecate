-- A coroutine is a function that can pause and be resumed, with plain Lua.
-- Run it from the project directory: `hecate run tour/coroutines.lua`.
local events = {}

-- A lookup that asks a service, then pauses until the answer is there.
local lookup = coroutine.create(function(isbn)
  events[#events + 1] = "asks about " .. isbn
  local answer = coroutine.yield("waiting for the library")
  events[#events + 1] = "resumed with " .. answer
  return "done"
end)

print(coroutine.resume(lookup, "9780441172719"))
-- Prints: true	waiting for the library
print(coroutine.status(lookup))
-- Prints: suspended
print(coroutine.resume(lookup, "Dune"))
-- Prints: true	done
print(table.concat(events, "; "))
-- Prints: asks about 9780441172719; resumed with Dune

-- Two lookups and a loop that resumes them: the smallest possible scheduler.
-- Each one runs until its first pause, so both questions are asked before
-- either answer is used.
local log = {}
local function new_lookup(name)
  return coroutine.create(function()
    log[#log + 1] = name .. " asks"
    coroutine.yield() -- the wait for the answer
    log[#log + 1] = name .. " has its answer"
  end)
end

local lookups = { new_lookup("library"), new_lookup("publisher") }
for _ = 1, 2 do
  for _, running in ipairs(lookups) do coroutine.resume(running) end
end
print(table.concat(log, "\n"))
-- Prints: library asks
-- publisher asks
-- library has its answer
-- publisher has its answer
