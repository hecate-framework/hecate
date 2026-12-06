-- Starts the application: `hecate serve`, or `lua main.lua` from this
-- directory (port from PORT, default 8080). The environment comes from
-- `hecate serve --env <name>` or the variable HECATE_ENV; without either it
-- is `production`, which needs the database password from its own source.
package.path = "src/?.lua;src/?/init.lua;" .. package.path

local reactor = require("hecate.reactor")
local bookshelf = require("bookshelf")
local settings = require("bookshelf.settings")

local configuration = settings.load()
local port = tonumber(os.getenv("PORT") or "") or 8080
local app = bookshelf.application({ configuration = configuration, server = { host = "127.0.0.1", port = port } })
reactor.run(function() app:serve() end)
