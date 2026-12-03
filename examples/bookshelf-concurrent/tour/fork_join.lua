-- Fetch the record of a book from three sources at once. Run it from the
-- project directory: `hecate run tour/fork_join.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local records = require("shelfwork.records")
local sources = require("shelfwork.sources")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

-- A virtual clock: the durations are exact. A real program calls
-- `reactor.run(main)`.
reactor.Reactor({ clock = "virtual" }):run(function()
  local isbn = "9780441172719"

  -- By hand: `fork` starts a computation and returns a future at once;
  -- `join` waits for the futures and returns their values in argument order.
  local library, publisher = reactor.join(
    reactor.fork(sources.fetch, sources.library, isbn),
    reactor.fork(sources.fetch, sources.publisher, isbn))
  print(library.title, publisher.pages)
  -- Prints: Dune	412

  -- The same with every source, merged into one record.
  local started = reactor.now()
  local record = records.fetch(isbn)
  print(pretty(record))
  -- Prints: {
  --   "author": "Frank Herbert",
  --   "cover": "https://covers.example/dune.jpg",
  --   "isbn": "9780441172719",
  --   "pages": 412,
  --   "title": "Dune"
  -- }
  print(("%.2f s"):format(reactor.now() - started))
  -- Prints: 0.03 s

  -- A book that no source knows is a record with only its ISBN.
  print(pretty(records.fetch("9780140449136")))
  -- Prints: {
  --   "isbn": "9780140449136"
  -- }

  -- One source is down: the others are cancelled, and the failure is raised
  -- by the scope, after the time of the first failure, not of the slowest.
  started = reactor.now()
  local ok, err = pcall(records.fetch, isbn, { sources.library, sources.archive, sources.covers })
  print(ok, err, ("%.2f s"):format(reactor.now() - started))
  -- Prints: false	archive: connection refused	0.01 s
end)
