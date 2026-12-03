-- What a client reads when it cannot trust a server, and what it cannot
-- switch off. Repository only: it needs the native TLS module
-- (`lua tools/run.lua build-native net`) and the throwaway certificates of
-- `packages/net/tests/fixtures`: run it from a checkout of the repository.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local tls = require("shelfnet.tls")

--- The reason of the error a client reads, or `nil` when it connected.
local function refusal(port, options)
  options.family, options.system_roots = "inet", false
  local ok, err = pcall(net.connect_tls, "localhost", port, options)
  if ok then
    err:shutdown() -- close_notify, so that the worker sees a clean end
    err:close()
    return nil
  end
  assert(core.is_instance_of(err, net.TlsError))
  ---@cast err any
  return err.context.reason
end

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local port = listener:local_address().port
  local serving = reactor.fork(tls.serve, listener, {}, "server.pem", "server.key")

  -- Each way a client can refuse a server names its reason.
  print(refusal(port, { ca_pem = tls.fixture("other_ca.pem") }))
  -- Prints: untrusted_issuer
  print(refusal(port, { ca_pem = tls.fixture("ca.pem"), server_name = "library.example" }))
  -- Prints: name_mismatch
  print(refusal(port, { ca_pem = tls.fixture("ca.pem"), alpn = { "other" } }))
  -- Prints: alpn_mismatch
  print(refusal(port, { ca_pem = tls.fixture("ca.pem") }))
  -- Prints: nil

  -- A certificate outside its validity period.
  local old <close> = net.listen("127.0.0.1", 0)
  local serving_old = reactor.fork(tls.serve, old, {}, "expired.pem", "expired.key")
  print(refusal(old:local_address().port, { ca_pem = tls.fixture("expired_ca.pem") }))
  -- Prints: expired

  -- A server that hangs up without `close_notify` cannot tell the client that
  -- the answer is complete: the end of the stream is an error, not an end.
  local rude <close> = net.listen("127.0.0.1", 0)
  local config = net.tls.server_config({
    cert_pem = tls.fixture("server.pem"), key_pem = tls.fixture("server.key"),
  })
  reactor.fork(function()
    local peer = net.tls.accept(rude:accept(), config)
    peer:write("OK Dune\n")
    peer:close() -- no `shutdown` first: no close_notify
  end)
  local victim <close> = net.connect_tls("localhost", rude:local_address().port, {
    family = "inet", ca_pem = tls.fixture("ca.pem"), system_roots = false,
  })
  local reader = victim:reader()
  print(reader:read_line())
  -- Prints: OK Dune
  local complete, truncated = pcall(reader.read_line, reader)
  ---@cast truncated any
  print(complete, truncated.context.reason)
  -- Prints: false	truncated

  -- There is no option that skips the verification, and a mistyped one is an
  -- error, not a silent no-op.
  local accepted, err = pcall(net.tls.client_config, { verify = false })
  print(accepted, core.name(err))
  -- Prints: false	ArgumentError

  serving_old:cancel()
  serving:cancel()
end)
