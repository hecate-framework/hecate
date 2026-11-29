-- Translation status of a documentation page (front matter `source_revision`).
local M = {}

--- Reads `source_revision` from the front matter of a page.
---@param text string
---@return string? revision
function M.source_revision(text)
  local front = text:match("^%-%-%-\r?\n(.-)\r?\n%-%-%-")
  if not front then return nil end
  return front:match("\n?source_revision:%s*([%w]+)%s*") or front:match("^source_revision:%s*([%w]+)")
end

--- Classifies one translated page.
---@param revision string? the stamp of the translation
---@param changed fun(revision: string): boolean?  true when the English page changed since the revision, nil when the revision is unknown
---@return "ok"|"unstamped"|"unknown"|"stale"
function M.status(revision, changed)
  if not revision then return "unstamped" end
  local c = changed(revision)
  if c == nil then return "unknown" end
  return c and "stale" or "ok"
end

return M
