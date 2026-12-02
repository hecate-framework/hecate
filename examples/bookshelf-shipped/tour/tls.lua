-- The application over HTTPS. The certificate and the key are the throwaway
-- files of the tests of `hecate.net` (use your own, see the guide). Run it
-- from the project directory: `hecate run tour/tls.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local core = require("hecate.core")
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)[/\\]") or "."
local fixtures = here .. "/../../../packages/net/tests/fixtures/"

--- Reads a whole file.
local function read(path)
  local file = assert(io.open(path, "rb"))
  local text = file:read("a")
  file:close()
  return text
end

-- The two files are named by the configuration, as a deployment names them.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_HTTP__TLS__CERTIFICATE_FILE = fixtures .. "server.pem",
  HECATE_HTTP__TLS__KEY_FILE = fixtures .. "server.key",
}
local configuration = config.load({
  properties = serving.properties,
  getenv = function(name) return variables[name] end,
  -- No file of `config/`: the script does not depend on where it runs.
  read_file = function() return nil, "no such file", true end,
})

reactor.run(function()
  local app = bookshelf.application({
    configuration = configuration,
    server = serving.server_options(configuration),
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local url = "https://localhost:" .. app:local_address().port .. "/health"

  -- A client that trusts the authority that signed the certificate.
  local trusting <close> = http.Client({
    tls = { ca_pem = read(fixtures .. "ca.pem"), system_roots = false },
  })
  local health = trusting:get(url)
  print(health.status, json.encode(health:read_json()))
  -- Prints: 200	{"status":"ok"}

  -- A client that knows only the authorities of the operating system
  -- refuses the connection: nobody it trusts vouches for this certificate.
  local strict <close> = http.Client()
  local refused, failure = pcall(strict.get, strict, url)
  print(refused, core.name(failure), (failure --[[@as table]]).context.reason)
  -- Prints: false	TlsError	untrusted_issuer

  app:shutdown()
  reactor.join(running)
end)
