-- UDP: a notifier hears about every book added to the shelf. Each datagram is
-- one message; none is split or merged with another. Run it from the project
-- directory: `hecate run tour/datagrams.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local notifier <close> = net.bind_udp("127.0.0.1", 0)
  local importer <close> = net.bind_udp("127.0.0.1", 0)
  local target = notifier:local_address().port

  -- `send_to` takes a numeric address: resolve a name first with `net.resolve`.
  for _, isbn in ipairs({ "9780441172719", "9780141439587", "9780156001311" }) do
    importer:send_to("127.0.0.1", target, "added " .. isbn)
  end
  for _ = 1, 3 do
    local payload, from = notifier:receive_from()
    print(payload, from.ip, from.port == importer:local_address().port)
    -- Prints: added 9780441172719	127.0.0.1	true
    -- added 9780141439587	127.0.0.1	true
    -- added 9780156001311	127.0.0.1	true
  end
end)
