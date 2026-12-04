-- The bookshelf asks another service about an ISBN: what comes back, what
-- the pool does, and each way the call can fail. The other service is a fake
-- on a local port. Run it from the project directory:
-- `hecate run tour/client.lua`.
package.path = "src/?.lua;src/?/init.lua;" .. package.path
local http = require("hecate.http")
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local Enrichment = require("bookshelf.enrichment")
local fake_lookup = require("bookshelf.fake_lookup")

--- Writes a value as indented JSON, members in alphabetical order.
local function pretty(value)
  return json.encode(value, { pretty = true, canonical = true })
end

reactor.run(function()
  local fake = fake_lookup.start()
  -- One client for the whole program: it owns the pool of connections.
  local client <close> = http.Client({ request_timeout = 10 })
  local enrichment = Enrichment(client, { url = fake.url, timeout = 0.3 })

  -- The happy path: the service knows the book.
  local found = enrichment:lookup(fake_lookup.DUNE)
  print(pretty(found))
  -- Prints: {
  --   "pages": 412,
  --   "publisher": "Chilton Books",
  --   "subjects": [
  --     "science fiction",
  --     "ecology"
  --   ]
  -- }
  print(fake.requests[#fake.requests])
  -- Prints: GET /isbn/9780441172719

  -- A second call reuses the connection of the first one.
  enrichment:lookup(fake_lookup.DUNE)
  local stats = client:pool_stats()
  print(stats.origins, stats.idle)
  -- Prints: 1	1

  -- A redirect is followed: the service moved Emma, and the client went on.
  local emma = enrichment:lookup(fake_lookup.EMMA)
  print(emma.publisher, #fake.requests)
  -- Prints: John Murray	4
  print(table.concat(fake.requests, "\n"))
  -- Prints: GET /isbn/9780441172719
  -- GET /isbn/9780441172719
  -- GET /isbn/9780141439587
  -- GET /catalogue/9780141439587

  -- The same request, told not to follow: the redirect itself comes back.
  local url = fake.url .. "/isbn/" .. fake_lookup.EMMA
  local moved = client:get(url, { redirects = false })
  print(moved.status, moved.fields:get("Location"))
  -- Prints: 301	/catalogue/9780141439587

  -- Each failure becomes a reason the caller can act on.
  local cases = {
    { "no such book", "9780000000009" },
    { "too slow", fake_lookup.SLOW },
    { "server error", fake_lookup.BROKEN },
    { "not JSON", fake_lookup.GARBLED },
    { "redirect loop", fake_lookup.LOOP },
  }
  for _, case in ipairs(cases) do
    local details, reason = enrichment:lookup(case[2])
    print(case[1], details, reason)
    -- Prints: no such book	nil	unknown
    -- too slow	nil	timeout
    -- server error	nil	unavailable
    -- not JSON	nil	bad_answer
    -- redirect loop	nil	bad_answer
  end

  -- And when nothing listens any more.
  fake.stop()
  local details, reason = enrichment:lookup(fake_lookup.DUNE)
  print("nothing listens", details, reason)
  -- Prints: nothing listens	nil	unreachable
end)
