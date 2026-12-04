-- The record of a book: what every source knows, merged.
local reactor = require("hecate.reactor")
local sources = require("shelfwork.sources")

---@class shelfwork.Record
---@field isbn string
---@field title? string
---@field author? string
---@field pages? integer
---@field cover? string

local records = {}

--- Asks every source about an ISBN at the same time and merges the answers.
--- The calls overlap, so the record takes as long as the slowest source, not
--- the sum of them. If a source fails, the others are cancelled and the
--- failure is raised.
---@async
---@param isbn string
---@param list? shelfwork.Source[]  the sources to ask, `sources.all` by default
---@return shelfwork.Record
function records.fetch(isbn, list)
  return reactor.scope(function(scope)
    local futures = {}
    for index, source in ipairs(list or sources.all) do
      futures[index] = scope:fork(sources.fetch, source, isbn)
    end
    local record = { isbn = isbn }
    for _, future in ipairs(futures) do
      for key, value in pairs(future:value() or {}) do record[key] = value end
    end
    return record
  end)
end

return records
