-- A response whose length is not known in advance is sent in chunks. Run it
-- from the project directory: `hecate run tour/wire_chunked.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

-- An action whose content is a function that writes it piece by piece.
local function action()
  return http.Response(200, {
    content = function(write)
      write("Dune\n")
      write("Emma\n")
    end,
  })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)

  -- Each chunk is its size in hexadecimal, then its bytes; a chunk of size 0
  -- ends the content.
  print(wire.visible(wire.converse(listener:local_address().port, table.concat({
    "GET /titles HTTP/1.1\r\n",
    "Host: localhost\r\n",
    "Connection: close\r\n",
    "\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Transfer-Encoding: chunked\r\n
  -- Connection: close\r\n
  -- \r\n
  -- 5\r\n
  -- Dune
  -- \r\n
  -- 5\r\n
  -- Emma
  -- \r\n
  -- 0\r\n
  -- \r\n
  --

  server:shutdown()
  reactor.join(serving)
end)
