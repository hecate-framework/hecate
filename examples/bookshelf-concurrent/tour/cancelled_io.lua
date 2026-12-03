-- What a cancelled read, accept and write leave behind, on a notifier that
-- tells the bookshelf when a book arrives. Run it from the project directory:
-- `hecate run tour/cancelled_io.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

-- This script uses the real clock: sockets are real.
reactor.run(function()
  local listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local port = listener:local_address().port

  -- An accept that nobody answers is cancelled; the listener is intact and
  -- accepts the connection that comes later.
  local ok, err = pcall(reactor.deadline, 0.05, function() return listener:accept() end)
  print(ok, core.name(err), listener:is_closed())
  -- Prints: false	DeadlineExceededError	false

  local notifier = reactor.fork(function()
    local peer <close> = listener:accept()
    reactor.sleep(0.15) -- the notifier has nothing to say yet
    peer:write("new book: 9780441172719\n")
  end)
  local stream <close> = reactor.connect_tcp("127.0.0.1", port)

  -- A read that is cancelled loses nothing: ask again.
  ok, err = pcall(reactor.deadline, 0.05, function() return stream:read() end)
  print(ok, core.name(err), stream:is_closed())
  -- Prints: false	DeadlineExceededError	false
  print((assert(stream:read()):gsub("\n$", "")))
  -- Prints: new book: 9780441172719

  -- A write cannot be taken back: the system may have sent part of it. A
  -- cancelled write closes the stream. Here the peer never reads, so a
  -- large write waits for room that does not come.
  reactor.join(notifier)
  local deaf_listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local deaf = reactor.fork(function()
    local peer <close> = deaf_listener:accept()
    reactor.sleep(0.5) -- never reads
  end)
  local sender <close> = reactor.connect_tcp("127.0.0.1", deaf_listener:local_address().port)
  ok, err = pcall(reactor.deadline, 0.05, function() sender:write(("x"):rep(64 * 1024 * 1024)) end)
  print(ok, core.name(err), sender:is_closed())
  -- Prints: false	DeadlineExceededError	true
  deaf:cancel()
end)
