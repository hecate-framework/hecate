-- A bookshelf worker over TCP: it answers one line with one line. Run it from
-- the project directory: `hecate run tour/lookup.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local catalogue = {
  ["9780441172719"] = "Dune",
  ["9780141439587"] = "Emma",
}

reactor.run(function()
  -- Port 0 asks the system for a free port; `local_address` tells which.
  local listener <close> = net.listen("127.0.0.1", 0)
  local address = listener:local_address()
  print(address.ip, address.port > 0, address.family)
  -- Prints: 127.0.0.1	true	inet

  local serving = reactor.fork(shelfnet.serve, listener, catalogue)

  local client <close> = net.connect("127.0.0.1", address.port)
  local reader, writer = client:reader(), client:writer()
  print(shelfnet.find(reader, writer, "9780441172719"))
  -- Prints: OK Dune
  print(shelfnet.find(reader, writer, "9780000000000"))
  -- Prints: NONE

  -- A request the protocol does not know is answered, not ignored.
  writer:write("LIST\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: ERR expected FIND <isbn>

  -- A line longer than the worker accepts ends the conversation.
  writer:write(("9"):rep(200) .. "\n")
  writer:flush()
  print(reader:read_line())
  -- Prints: ERR line too long
  print(reader:read_line())
  -- Prints: nil

  serving:cancel()
end)
