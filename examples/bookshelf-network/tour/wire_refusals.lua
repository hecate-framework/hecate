-- What the server refuses, and the status it answers, for a head that never
-- ends, content over the limit, two lengths and a target of 9000 bytes. Run it
-- from the project directory: `hecate run tour/wire_refusals.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local http = require("hecate.http")
local wire = require("shelfnet.wire")

local function action(request)
  return http.Response(200, { content = request:read_content() })
end

reactor.run(function()
  -- Small limits, so that each refusal comes quickly.
  local server = http.Server(action, { port = 0, head_timeout = 0.3, max_content = 16 })
  local listener = server:listen()
  local serving = reactor.fork(server.serve, server, listener)
  local port = listener:local_address().port

  local requests = {
    -- The head stops before its empty line: the client has gone quiet.
    "GET / HTTP/1.1\r\nHost: localhost\r\n",
    -- 17 bytes of content, the limit is 16.
    "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 17\r\n\r\n" .. ("x"):rep(17),
    -- Two ways to say where the content ends: a request smuggler's tool.
    "POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: 4\r\n"
      .. "Transfer-Encoding: chunked\r\n\r\n0\r\n\r\n",
    -- A target longer than the parser accepts.
    "GET /" .. ("a"):rep(9000) .. " HTTP/1.1\r\nHost: localhost\r\n\r\n",
  }
  for _, request in ipairs(requests) do
    print(wire.status(wire.converse(port, request)))
    -- Prints: 408 Request Timeout
    -- 413 Content Too Large
    -- 400 Bad Request
    -- 414 URI Too Long
  end

  server:shutdown()
  reactor.join(serving)
end)
