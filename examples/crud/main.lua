-- `hecate serve`, or `lua main.lua` from this directory (port from PORT).
-- Apply the migrations first: `hecate migrate`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local crud = require("crud")
local settings = require("crud.settings")

local port = tonumber(os.getenv("PORT") or "") or 8080
local app = crud.application({
  configuration = settings.load(),
  server = { host = "127.0.0.1", port = port },
  openapi = { info = { title = "crud", version = "0.1.0" } },
})
reactor.run(function() app:serve() end)
