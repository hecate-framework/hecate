-- What an offloaded function may capture, receive and return, and how its
-- failures arrive. Run it from the project directory:
-- `hecate run tour/offload_rules.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")

reactor.run(function()
  -- A function that uses a local of the code around it cannot travel: the
  -- pool thread has no such variable. It is refused before anything runs.
  local rounds = 3
  local ok, err = pcall(reactor.offload, function() return rounds end)
  print(ok, core.name(err))
  -- Prints: false	ArgumentError
  print(err.message:match("captures the local variable %w+"))
  -- Prints: captures the local variable rounds

  -- Pass it as an argument.
  print(reactor.offload(function(n) return n * 2 end, rounds))
  -- Prints: 6

  -- Plain tables are copied, in and out: the pool never sees your table.
  local shelf = { { title = "Dune", pages = 412 }, { title = "Emma", pages = 474 } }
  local total = reactor.offload(function(list)
    local sum = 0
    for _, book in ipairs(list) do sum = sum + book.pages end
    list[1].title = "changed on the pool"
    return sum
  end, shelf)
  print(total, shelf[1].title)
  -- Prints: 886	Dune

  -- An instance of a class has a metatable: it does not cross.
  local Book = core.class("Book")
  core.finalise(Book)
  ok, err = pcall(reactor.offload, function(book) return book end, Book())
  print(ok, core.name(err))
  -- Prints: false	ArgumentError

  -- An error of the function reaches the caller as an `OffloadError`.
  ok, err = pcall(reactor.offload, function() error("corrupt catalogue", 0) end)
  print(core.name(err), err.context.reason, err.message)
  -- Prints: OffloadError	raised	reactor.offload: corrupt catalogue
end)
