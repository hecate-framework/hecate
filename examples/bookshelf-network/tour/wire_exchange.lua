-- HTTP as bytes: what a client writes and what the server answers. Run it from
-- the project directory: `hecate run tour/wire_exchange.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

local BOOKS = { ["9780441172719"] = "Dune" }

-- The action answers a request: the title of a book, or a 404.
local function action(request)
  local isbn = request.path:match("^/books/(%d+)$")
  if isbn and BOOKS[isbn] then
    return http.Response(200, { content = BOOKS[isbn] })
  end
  return http.Response(404, { content = "no such book" })
end

reactor.run(function()
  local server = http.Server(action, { port = 0 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local port = listener:local_address().port

  -- A request is a start line, fields, an empty line and the content.
  print(wire.visible(wire.converse(port, table.concat({
    "GET /books/9780441172719 HTTP/1.1\r\n",
    "Host: localhost\r\n",
    "Connection: close\r\n",
    "\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Content-Length: 4\r\n
  -- Connection: close\r\n
  -- \r\n
  -- Dune

  -- Two requests sent at once on one connection are answered in order, and
  -- the connection stays open between them. The first answer ends where its
  -- `Content-Length` says: after `Dune`.
  print(wire.visible(wire.converse(port, table.concat({
    "GET /books/9780441172719 HTTP/1.1\r\nHost: localhost\r\n\r\n",
    "GET /books/0 HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n",
  }))))
  -- Prints: HTTP/1.1 200 OK\r\n
  -- Content-Length: 4\r\n
  -- \r\n
  -- DuneHTTP/1.1 404 Not Found\r\n
  -- Content-Length: 12\r\n
  -- Connection: close\r\n
  -- \r\n
  -- no such book

  server:shutdown()
  reactor.join(serving)
end)
