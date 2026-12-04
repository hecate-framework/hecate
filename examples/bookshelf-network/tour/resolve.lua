-- DNS: a name becomes numeric addresses, in the order of the resolver. Run it
-- from the project directory: `hecate run tour/resolve.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  for _, address in ipairs(net.resolve("localhost", { family = "inet" })) do
    print(address.ip, address.family)
    -- Prints: 127.0.0.1	inet
  end

  -- Connecting does it for you: the host of `net.connect` may be a name.
  local listener <close> = net.listen("127.0.0.1", 0)
  local client <close> = net.connect("localhost", listener:local_address().port, { family = "inet" })
  print(client:peer_address().ip)
  -- Prints: 127.0.0.1
end)
