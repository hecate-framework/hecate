-- A primary accepts connections and hands them to a worker process. Run it
-- from the project directory: `hecate run tour/hand_over.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- The worker: receives a message and a connection, answers on the
-- connection, and tells its primary that it is done.
local WORKER = [[
local reactor = require('hecate.reactor')
reactor.run(function()
  local primary = reactor.ipc.parent()
  while true do
    local message, connection = primary:receive()
    if message == nil then break end -- the primary closed the pipe
    connection:write('worker: ' .. message .. ' served\n')
    connection:close()
    primary:send('done')
  end
end)
]]

reactor.run(function()
  local listener <close> = reactor.listen_tcp("127.0.0.1", 0)
  local port = listener:local_address().port

  -- Two readers connect and wait for an answer.
  local readers = {}
  for n = 1, 2 do
    readers[n] = reactor.fork(function()
      local connection <close> = reactor.connect_tcp("127.0.0.1", port)
      return connection:read()
    end)
  end

  local process = reactor.spawn(arg[-1], { "-e", WORKER }, {
    ipc = true,
    env = { LUA_PATH_5_5 = package.path, LUA_CPATH_5_5 = package.cpath },
  })
  local peer <close> = assert(process.ipc)

  -- The primary accepts each connection and hands it over with a message.
  -- Then it waits for the acknowledgement before it goes on: the hand-over
  -- is complete only then.
  for n = 1, 2 do
    peer:send("reader " .. n, listener:accept())
    print((peer:receive()))
    -- Prints: done
    -- done
  end

  -- Which client connects first is not specified, so the two answers are
  -- sorted before they are printed.
  local first, second = reactor.join(readers[1], readers[2])
  local answers = { (first:gsub("\n$", "")), (second:gsub("\n$", "")) }
  table.sort(answers)
  print(answers[1], answers[2])
  -- Prints: worker: reader 1 served	worker: reader 2 served

  peer:close()
  process:wait()
end)
