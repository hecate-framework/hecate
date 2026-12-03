-- What a client reads when nobody listens. Run it from the project directory:
-- `hecate run tour/connect_refused.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  -- A port that was free a moment ago, and has no listener now.
  local listener = net.listen("127.0.0.1", 0)
  local port = listener:local_address().port
  listener:close()

  local ok, err = pcall(net.connect, "127.0.0.1", port)
  ---@cast err any
  print(ok, core.is_instance_of(err, reactor.TransportError))
  -- Prints: false	true
  print(err.context.errno, err.context.host, err.context.port == port)
  -- Prints: ECONNREFUSED	127.0.0.1	true
  print(#err.context.attempts, err.context.attempts[1].address)
  -- Prints: 1	127.0.0.1

  -- An option that does not exist is refused before anything is resolved.
  local mistyped, refusal = pcall(net.connect, "127.0.0.1", port, { timeout = 5 })
  print(mistyped, core.name(refusal))
  -- Prints: false	ArgumentError
end)
