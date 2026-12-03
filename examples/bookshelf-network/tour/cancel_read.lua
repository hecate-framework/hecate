-- Cancellation: a deadline around a read on a silent worker. The read is
-- withdrawn and nothing is lost. Run it from the project directory:
-- `hecate run tour/cancel_read.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  local answer = reactor.Channel()
  reactor.fork(function()
    local peer <close> = listener:accept()
    answer:receive() -- silent until told to answer
    peer:write("OK Dune\n")
    peer:read() -- until the client closes
  end)

  local client <close> = net.connect("127.0.0.1", listener:local_address().port)
  local reader = client:reader()
  local ok, failure = pcall(reactor.deadline, 0.05, function() return reader:read_line() end)
  print(ok, core.is_instance_of(failure, core.DeadlineExceededError), client:is_closed())
  -- Prints: false	true	false

  -- The stream and the reader are intact: the late answer is read now.
  answer:send(true)
  print(reader:read_line())
  -- Prints: OK Dune
end)
