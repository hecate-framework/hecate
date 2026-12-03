-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory. Where it listens, its limits and its TLS files come from the
-- `http` section of the configuration (`HECATE_HTTP__PORT`, ...); the
-- number of worker processes from `server.workers`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local config = require("hecate.config")
local bookshelf = require("bookshelf")
local serving = require("bookshelf.serving")

local configuration = config.load({ properties = serving.properties })
local app = bookshelf.application({
  configuration = configuration,
  server = serving.server_options(configuration),
})
reactor.run(function() app:serve() end)
