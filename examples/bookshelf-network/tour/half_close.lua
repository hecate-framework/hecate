-- Half-close: an importer sends its ISBNs, says that nothing more follows, and
-- keeps reading to get the receipt. Run it from the project directory:
-- `hecate run tour/half_close.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local net = require("hecate.net")

reactor.run(function()
  local listener <close> = net.listen("127.0.0.1", 0)
  reactor.fork(function()
    local peer <close> = listener:accept()
    local reader, writer = peer:reader(), peer:writer()
    local count = 0
    while reader:read_line() do count = count + 1 end -- until the half-close
    writer:write(("imported %d books\n"):format(count))
    writer:flush()
  end)

  local importer <close> = net.connect("127.0.0.1", listener:local_address().port)
  importer:write("9780441172719\n9780141439587\n9780156001311\n")
  importer:shutdown() -- nothing more from this side; the stream stays readable
  print(importer:reader():read_line())
  -- Prints: imported 3 books
end)
