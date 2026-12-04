-- Back-pressure: an importer writes a huge export to a worker that has not
-- started to read, and `write` suspends. Run it from the project directory:
-- `hecate run tour/backpressure.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local release = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    release:receive() -- the worker is busy: it reads nothing yet
    while peer:read() do end
  end)

  local importer = net.connect("127.0.0.1", listener:local_address().port)
  local block = ("x"):rep(65536)
  local sent = 0
  local ok, err = pcall(reactor.deadline, 0.3, function()
    for _ = 1, 4096 do -- 256 MiB, far more than the buffers of the system
      importer:write(block)
      sent = sent + #block
    end
  end)
  print(ok, core.is_instance_of(err, core.DeadlineExceededError))
  -- Prints: false	true
  print(sent > 0, sent < 4096 * #block)
  -- Prints: true	true

  -- A write that was cancelled closes the stream: how much of it left is
  -- unknown.
  print(importer:is_closed())
  -- Prints: true
  release:send(true)
end)
