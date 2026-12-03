-- Two members borrow the last copy of a book. Run it from the project
-- directory: `hecate run tour/lending.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local copies = 1
  local lent = {}

  -- Check the stock, check the member's card with another service, then take
  -- the copy. The second step suspends, and another member can run there.
  local function lend(member)
    if copies > 0 then
      reactor.sleep(0.01) -- a suspension point
      copies = copies - 1
      lent[#lent + 1] = member
    end
  end

  reactor.join(reactor.fork(lend, "ada"), reactor.fork(lend, "grace"))
  print(copies, table.concat(lent, ", "))
  -- Prints: -1	ada, grace

  -- The same, with the whole sequence under a mutex: one member at a time.
  copies, lent = 1, {}
  local mutex = reactor.Mutex()
  local function lend_exclusively(member)
    local permit <close> = mutex:lock() -- released when the function ends
    lend(member)
  end

  reactor.join(reactor.fork(lend_exclusively, "ada"), reactor.fork(lend_exclusively, "grace"))
  print(copies, table.concat(lent, ", "))
  -- Prints: 0	ada
end)
