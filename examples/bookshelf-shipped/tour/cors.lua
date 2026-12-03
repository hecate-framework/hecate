-- Why the viewer can read the contract: the CORS fields that the application
-- sends for the origin of the viewer, and only for it. Run it from the
-- project directory: `hecate run tour/cors.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local config = require("hecate.config")
local http = require("hecate.http")
local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

-- The settings of compose.dev.yaml, as the environment of the application.
local variables = {
  HECATE_SERVER__WORKERS = "1",
  HECATE_HTTP__PORT = "0",
  HECATE_CORS__ENABLED = "true",
  HECATE_CORS__ALLOWED_ORIGINS = "http://localhost:8081",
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
    -- Served in any environment here (by default only in development).
    openapi = { enabled = true, info = { title = "bookshelf", version = "0.1.0" } },
    signals = false,
  })
  local running = reactor.fork(app.serve, app)
  while app:local_address() == nil do reactor.sleep(0.01) end
  local url = "http://127.0.0.1:" .. app:local_address().port .. "/openapi.json"
  local client <close> = http.Client()

  -- A page of another site: the answer carries no permission, so the
  -- browser keeps the script of that page from reading it.
  local other = client:get(url, { fields = { Origin = "https://evil.example" } })
  print(other.status, other.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	nil

  -- The page of the viewer: its origin is allowed, and the answer says so.
  local viewer = client:get(url, { fields = { Origin = "http://localhost:8081" } })
  print(viewer.status, viewer.fields:get("Access-Control-Allow-Origin"))
  -- Prints: 200	http://localhost:8081
  print(viewer.fields:get("Vary"))
  -- Prints: Origin

  app:shutdown()
  reactor.join(running)
end)
