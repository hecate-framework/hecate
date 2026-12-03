-- Take the first answer, and stop a loop on a signal. Run it from the project
-- directory: `hecate run tour/select.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  --- Asks one mirror of the cover service.
  local function mirror(name, delay)
    return reactor.fork(function()
      reactor.sleep(delay)
      return "cover from " .. name
    end)
  end

  -- The first mirror to answer wins; the other one is cancelled.
  local far, near = mirror("eu", 0.05), mirror("us", 0.02)
  local index, cover = reactor.select(far, near)
  print(index, cover)
  -- Prints: 2	cover from us

  -- The loser is told to stop; it stops at its next turn, not at once.
  reactor.sleep(0)
  print(far:state(), near:state())
  -- Prints: cancelled	completed

  -- A channel operation is an alternative too. This loop handles ISBNs until
  -- a stop request arrives.
  local jobs, stop = reactor.Channel(0), reactor.Channel(0)
  reactor.fork(function()
    jobs:send("9780441172719")
    jobs:send("9780141439587")
    reactor.sleep(0.01)
    stop:send("stop")
  end)
  local handled = {}
  while true do
    local which, value = reactor.select(jobs:receive_op(), stop:receive_op())
    if which == 2 then break end
    handled[#handled + 1] = value
  end
  print(table.concat(handled, ", "))
  -- Prints: 9780441172719, 9780141439587
end)
