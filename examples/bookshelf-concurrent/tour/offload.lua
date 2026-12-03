-- Fingerprint the books of a catalogue: CPU-bound work, on the reactor thread
-- and then on the thread pool. Run it from the project directory:
-- `hecate run tour/offload.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local json = require("hecate.json")
local reactor = require("hecate.reactor")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

--- A fingerprint of each book: the FNV-1a hash of its text, mixed `rounds`
--- times to make the work worth a thread. It captures nothing from the
--- surrounding code, so it can run in another Lua state: everything it needs
--- is an argument.
---@param books { isbn: string, title: string }[]
---@param rounds integer
---@return table<string, string> fingerprints  by ISBN
local function fingerprint_all(books, rounds)
  local result = {}
  for _, book in ipairs(books) do
    local text = book.isbn .. "|" .. book.title
    local hash = 0xcbf29ce484222325
    for _ = 1, rounds do
      for index = 1, #text do
        hash = (hash ~ text:byte(index)) * 0x100000001b3
      end
    end
    result[book.isbn] = ("%016x"):format(hash)
  end
  return result
end

local books = {
  { isbn = "9780441172719", title = "Dune" },
  { isbn = "9780141439587", title = "Emma" },
}
local ROUNDS = 100000

reactor.run(function()
  -- A ticker that counts the turns the reactor gives it. It runs whenever
  -- the main computation waits.
  local ticks = 0
  local ticker = reactor.fork(function()
    while true do
      reactor.sleep(0.001)
      ticks = ticks + 1
    end
  end)
  reactor.sleep(0.01)

  -- On the reactor thread: nothing else runs until the function returns.
  ticks = 0
  local inline = fingerprint_all(books, ROUNDS)
  print(("on the reactor: the ticker ran %d times meanwhile"):format(ticks))
  -- Prints: on the reactor: the ticker ran 0 times meanwhile

  -- On the thread pool: the caller waits, the reactor goes on.
  ticks = 0
  local offloaded = reactor.offload(fingerprint_all, books, ROUNDS)
  print(("on the pool: the ticker ran meanwhile: %s"):format(ticks > 0 and "yes" or "no"))
  -- Prints: on the pool: the ticker ran meanwhile: yes
  ticker:cancel()

  -- The same result: the table of results was copied back.
  print(pretty(offloaded))
  -- Prints: {
  --   "9780141439587": "e69d4db3c4909625",
  --   "9780441172719": "8bb20854a8aa05a5"
  -- }
  print(offloaded["9780441172719"] == inline["9780441172719"])
  -- Prints: true
end)
