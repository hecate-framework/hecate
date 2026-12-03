-- Three services that know something about a book, and one that is down.
-- They stand for the remote services a bookshelf asks: each call suspends for
-- the latency of the service, as a real request would, then answers.
local reactor = require("hecate.reactor")

---@class shelfwork.Source
---@field name string
---@field delay number  the latency of the service, in seconds
---@field data table<string, table>  what the service knows, by ISBN
---@field down? boolean  the service refuses connections

local sources = {}

---@type shelfwork.Source
sources.library = {
  name = "library",
  delay = 0.03,
  data = {
    ["9780441172719"] = { title = "Dune", author = "Frank Herbert" },
    ["9780141439587"] = { title = "Emma", author = "Jane Austen" },
  },
}

---@type shelfwork.Source
sources.publisher = {
  name = "publisher",
  delay = 0.01,
  data = {
    ["9780441172719"] = { pages = 412 },
    ["9780141439587"] = { pages = 474 },
  },
}

---@type shelfwork.Source
sources.covers = {
  name = "covers",
  delay = 0.02,
  data = {
    ["9780441172719"] = { cover = "https://covers.example/dune.jpg" },
  },
}

---@type shelfwork.Source
sources.archive = { name = "archive", delay = 0.01, data = {}, down = true }

--- The sources that a record is made from.
---@type shelfwork.Source[]
sources.all = { sources.library, sources.publisher, sources.covers }

--- Asks one source for an ISBN.
---@async
---@param source shelfwork.Source
---@param isbn string
---@return table? entry  what the source knows, nil when it knows nothing
function sources.fetch(source, isbn)
  reactor.sleep(source.delay)
  if source.down then error(source.name .. ": connection refused", 0) end
  return source.data[isbn]
end

return sources
