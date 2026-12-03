-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory (port from PORT, default 8080).
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local config = require("hecate.config")
local bookshelf = require("bookshelf")

-- The configuration: `config/<environment>.lua` and the `HECATE_*`
-- variables (`hecate serve --workers N` sets `HECATE_SERVER__WORKERS`).
-- Declare the keys of the application in `properties`.
local configuration = config.load({ properties = {} })
local port = tonumber(os.getenv("PORT") or "") or 8080
local app = bookshelf.application({
  configuration = configuration,
  server = { host = "127.0.0.1", port = port },
}, { lookup_url = os.getenv("LOOKUP_URL") })
reactor.run(function() app:serve() end)
