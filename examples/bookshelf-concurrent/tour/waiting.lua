-- Two questions to two services, one after the other and then at the same
-- time. Run it from the project directory: `hecate run tour/waiting.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local sources = require("shelfwork.sources")

local isbn = "9780441172719"

-- A virtual clock: time jumps to the next timer instead of passing, so the
-- durations below are exact and the same on every run. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local events = {}
  local function ask(source)
    events[#events + 1] = "ask " .. source.name
    local entry = sources.fetch(source, isbn)
    events[#events + 1] = "got " .. source.name
    return entry
  end

  -- One after the other: the second question waits for the first answer.
  local started = reactor.now()
  ask(sources.library)
  ask(sources.publisher)
  print(("%s (%.2f s)"):format(table.concat(events, ", "), reactor.now() - started))
  -- Prints: ask library, got library, ask publisher, got publisher (0.04 s)

  -- At the same time: both questions are asked, then both answers awaited.
  events = {}
  started = reactor.now()
  local library = reactor.fork(ask, sources.library)
  local publisher = reactor.fork(ask, sources.publisher)
  reactor.join(library, publisher)
  print(("%s (%.2f s)"):format(table.concat(events, ", "), reactor.now() - started))
  -- Prints: ask library, ask publisher, got publisher, got library (0.03 s)
end)
