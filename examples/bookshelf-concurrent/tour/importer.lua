-- Import many records with a few workers, and limit what a service sees. Run
-- it from the project directory: `hecate run tour/importer.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local reactor = require("hecate.reactor")
local importer = require("shelfwork.importer")
local sources = require("shelfwork.sources")

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbns = { "9780441172719", "9780141439587", "9780141439518", "9780140449136" }

  -- Four records, two workers at a time: two rounds of 0.03 s.
  local started = reactor.now()
  local finished = {}
  local imported = importer.run(isbns, 2, function(record)
    finished[#finished + 1] = record.isbn
  end)
  print(("%.2f s"):format(reactor.now() - started))
  -- Prints: 0.06 s
  print(table.concat(finished, ", "))
  -- Prints: 9780441172719, 9780141439587, 9780141439518, 9780140449136
  for index, record in ipairs(imported) do
    print(index, record.isbn, record.title or "(unknown)")
  end
  -- Prints: 1	9780441172719	Dune
  -- 2	9780141439587	Emma
  -- 3	9780141439518	(unknown)
  -- 4	9780140449136	(unknown)

  -- A semaphore bounds how many computations are inside a section at once:
  -- the library accepts two requests at a time, and five are made.
  local permits = reactor.Semaphore(2)
  local inside, peak = 0, 0
  started = reactor.now()
  local futures = {}
  for n = 1, 5 do
    futures[n] = reactor.fork(function()
      local permit <close> = permits:acquire()
      inside = inside + 1
      peak = math.max(peak, inside)
      sources.fetch(sources.library, isbns[1])
      inside = inside - 1
    end)
  end
  reactor.join(table.unpack(futures))
  print(("at most %d at once, %.2f s"):format(peak, reactor.now() - started))
  -- Prints: at most 2 at once, 0.09 s
end)
