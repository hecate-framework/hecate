-- A scope owns the computations forked in it. Run it from the project
-- directory: `hecate run tour/scope.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.Reactor({ clock = "virtual" }):run(function()
  local events = {}
  local slow
  local ok, err = pcall(reactor.scope, function(scope)
    slow = scope:fork(function()
      -- Runs when this computation ends, however it ends.
      local _ <close> = setmetatable({}, {
        __close = function() events[#events + 1] = "the library lookup is cleaned up" end,
      })
      reactor.sleep(5) -- a service that does not answer
    end)
    scope:fork(function()
      reactor.sleep(0.01)
      error("archive: connection refused", 0)
    end)
    -- The function of the scope ends here, but the scope does not: it waits
    -- for both computations.
  end)
  print(ok, err)
  -- Prints: false	archive: connection refused
  print(slow:state(), core.is_instance_of(select(2, pcall(slow.value, slow)), core.CancellationError))
  -- Prints: cancelled	true
  print(events[1])
  -- Prints: the library lookup is cleaned up
end)
