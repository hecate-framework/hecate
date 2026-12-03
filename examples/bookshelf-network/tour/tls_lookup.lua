-- The bookshelf worker over TLS: the conversation of `tour/lookup.lua`,
-- encrypted. Repository only: it needs the native TLS module
-- (`lua tools/run.lua build-native net`) and the throwaway certificates of
-- `packages/net/tests/fixtures`: run it from a checkout of the repository.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")
local tls = require("shelfnet.tls")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local serving = reactor.fork(tls.serve, listener, { ["9780441172719"] = "Dune" }, "server.pem", "server.key")

  -- The client trusts the authority that signed the certificate of the server,
  -- and nothing else; both sides agree on the application protocol.
  local client <close> = net.connect_tls("localhost", listener:local_address().port, {
    family = "inet", ca_pem = tls.fixture("ca.pem"), system_roots = false, alpn = { "shelf-line" },
  })
  print(client:version(), client:alpn())
  -- Prints: TLSv1.3	shelf-line
  print(shelfnet.find(client:reader(), client:writer(), "9780441172719"))
  -- Prints: OK Dune

  -- A clean end: `close_notify` tells the worker that nothing was cut.
  client:shutdown()
  serving:cancel()
end)
