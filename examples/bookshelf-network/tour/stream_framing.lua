-- A stream keeps the order of the bytes, not the boundaries of the writes.
-- Run it from the project directory: `hecate run tour/stream_framing.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local ready = reactor.Channel()
  local received = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    ready:receive() -- the importer has written everything
    received:send(peer:read(4096)) -- one read
  end)

  local importer <close> = net.connect("127.0.0.1", listener:local_address().port)
  importer:write("9780441172719\n")
  importer:write("9780141439587\n")
  importer:write("9780156001311\n")
  ready:send(true)

  -- Three writes of 14 bytes: one read returns what the system has received.
  local chunk = received:receive()
  print(#chunk, select(2, chunk:gsub("\n", "")))
  -- Prints: 42	3
end)
