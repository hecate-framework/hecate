-- Bound the time of a lookup, and share one deadline between two steps. Run
-- it from the project directory: `hecate run tour/deadline.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local core = require("hecate.core")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")
local sources = require("shelfwork.sources")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbn = "9780441172719"
  local started = reactor.now()

  -- In time: the lookup needs 0.03 s and has 0.05 s.
  local record = reactor.deadline(0.05, records.fetch, isbn)
  print(record.title, ("%.2f s"):format(reactor.now() - started))
  -- Prints: Dune	0.03 s

  -- Late: a mirror that takes 5 s. The deadline cancels the lookup, and with
  -- it every source it asked, and raises an error.
  local mirror = { name = "mirror", delay = 5, data = {} }
  started = reactor.now()
  local ok, err = pcall(reactor.deadline, 0.05, records.fetch, isbn, { sources.library, mirror })
  print(ok, core.name(err), ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	DeadlineExceededError	0.05 s

  -- Two steps with a timeout each: each one is in time, the pair is not.
  started = reactor.now()
  reactor.deadline(0.05, sources.fetch, sources.library, isbn)
  reactor.deadline(0.05, sources.fetch, sources.library, isbn)
  print(("two timeouts: %.2f s"):format(reactor.now() - started))
  -- Prints: two timeouts: 0.06 s

  -- Two steps that share one instant: the second gets what is left of it.
  started = reactor.now()
  local finish = reactor.at(started + 0.05)
  reactor.deadline(finish, sources.fetch, sources.library, isbn)
  ok, err = pcall(reactor.deadline, finish, sources.fetch, sources.library, isbn)
  print(ok, core.name(err), ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	DeadlineExceededError	0.05 s
end)
