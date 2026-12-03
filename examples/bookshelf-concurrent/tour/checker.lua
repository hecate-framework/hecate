-- Keep a checker process running and talk to it over a message pipe. Run it
-- from the project directory: `hecate run tour/checker.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")

-- The child is the Lua interpreter that runs this file (`arg[-1]`), so that the
-- script needs nothing installed. Yours is the program you want to keep.
local LUA = arg[-1]

-- The checker: reads ISBNs from its parent until the parent closes the pipe,
-- and answers whether the check digit of each one is right.
local CHECKER = [[
local reactor = require('hecate.reactor')
reactor.run(function()
  local parent = reactor.ipc.parent()
  while true do
    local isbn = parent:receive()
    if isbn == nil then break end -- the parent closed the pipe
    local sum = 0
    for i = 1, 13 do
      sum = sum + tonumber(isbn:sub(i, i)) * (i % 2 == 1 and 1 or 3)
    end
    parent:send(sum % 10 == 0 and 'valid' or 'invalid')
  end
end)
]]

reactor.run(function()
  -- A child that stays alive, with a message pipe to it.
  local process = reactor.spawn(LUA, { "-e", CHECKER }, {
    ipc = true,
    env = { LUA_PATH_5_5 = package.path, LUA_CPATH_5_5 = package.cpath },
  })
  local peer <close> = assert(process.ipc)
  for _, isbn in ipairs({ "9780441172719", "9780141439587", "9780441172710" }) do
    peer:send(isbn)
    print(isbn, (peer:receive()))
    -- Prints: 9780441172719	valid
    -- 9780141439587	valid
    -- 9780441172710	invalid
  end

  -- Closing our end tells the child that we are gone: its `receive` returns
  -- nil, it ends, and `wait` gives its status.
  peer:close()
  local status = process:wait()
  print(status.code, process:is_running())
  -- Prints: 0	false
end)
