-- A Unix-domain socket (a named pipe on Windows): the stream API is the one of
-- TCP, so the worker of `tour/lookup.lua` serves it unchanged. Run it from the
-- project directory: `hecate run tour/local_socket.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")
local shelfnet = require("shelfnet")

local WINDOWS = package.config:sub(1, 1) == "\\"
local name = ("shelf-%x-%d"):format(os.time(), math.random(0, 1 << 30))
local path = WINDOWS and ("\\\\.\\pipe\\" .. name)
  or ((os.getenv("TMPDIR") or "/tmp") .. "/" .. name .. ".sock")

reactor.run(function()
  -- The path must not exist; `mode` says who may connect (default: the owner).
  local listener <close> = net.listen_pipe(path, { mode = "owner" })
  local serving = reactor.fork(function()
    while true do
      reactor.fork(shelfnet.serve_connection, listener:accept(), { ["9780441172719"] = "Dune" })
    end
  end)

  local client <close> = net.connect_pipe(path)
  print(shelfnet.find(client:reader(), client:writer(), "9780441172719"))
  -- Prints: OK Dune
  print(client:path() == path)
  -- Prints: true
  serving:cancel()
end)
