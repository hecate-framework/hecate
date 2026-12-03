--- TLS helpers of the tour: throwaway certificates and a worker over TLS.
--- Repository only: the certificates are the test fixtures of `hecate.net`
--- and the native TLS module must be built
--- (`lua tools/run.lua build-native net`).
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local tls = {}

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."

--- The text of a throwaway certificate or key of the tests of `hecate.net`.
---@param name string
---@return string
function tls.fixture(name)
  local file = assert(io.open(here .. "/../../../../packages/net/tests/fixtures/" .. name, "rb"))
  local pem = file:read("a")
  file:close()
  return pem
end

--- Serves the lookup protocol over TLS with the given certificate and key,
--- one computation per connection: the handshake is bounded, and never runs
--- in the accept loop. Cancel its future to stop it.
---@param listener hecate.net.TcpListener
---@param catalogue shelfnet.Catalogue
---@param certificate string  the name of a fixture
---@param key string  the name of a fixture
function tls.serve(listener, catalogue, certificate, key)
  local config = net.tls.server_config({
    cert_pem = tls.fixture(certificate), key_pem = tls.fixture(key), alpn = { "shelf-line" },
  })
  while true do
    local connection = listener:accept()
    reactor.fork(function()
      local ok, peer = pcall(net.tls.accept, connection, config, { handshake_timeout = 5 })
      if not ok then return end
      shelfnet.serve_connection(peer, catalogue)
    end)
  end
end

return tls
