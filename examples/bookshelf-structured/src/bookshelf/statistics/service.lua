-- The statistics of the shelf. It needs the catalogue, and says so in its
-- binding (`requires`), not by reaching for it.
local core = require("hecate.core")

---@class bookshelf.structured.Stats
---@field _catalogue bookshelf.structured.Catalogue
---@overload fun(c: bookshelf.structured.Catalogue): bookshelf.structured.Stats
local Statistics = core.class("Statistics")

---@param catalogue bookshelf.structured.Catalogue
function Statistics:init(catalogue)
  self._catalogue = catalogue
end

--- The number of authors and books, and the books of each author.
---@return table
function Statistics:summary()
  local counts = self._catalogue:count_books_by_author()
  local per_author, total = {}, 0
  for _, author in ipairs(self._catalogue:authors()) do
    local books = counts[author.id] or 0
    per_author[#per_author + 1] = { author_id = author.id, name = author.name, books = books }
    total = total + books
  end
  return { authors = #per_author, books = total, per_author = per_author }
end

core.finalise(Statistics)

return Statistics
