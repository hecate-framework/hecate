-- Translation status of a documentation page (front matter `source_hash`).
--
-- A translated page records the hash of the content of the English page it translates, not a commit: a hash of the
-- content does not depend on the history, so a squash merge cannot break it, and a change of the English file is seen
-- before it is committed (owner decision, 2026-12-03, OQ-151).
local sha256 = require("lib.sha256")

local M = {}

--- The number of hexadecimal digits of the stamp (the first digits of the SHA-256 of the content).
M.LENGTH = 16

--- Reads `source_hash` from the front matter of a page.
---@param text string
---@return string? hash
function M.source_hash(text)
  local front = text:match("^%-%-%-\r?\n(.-)\r?\n%-%-%-")
  if not front then return nil end
  return front:match("\n?source_hash:%s*(%x+)%s*") or front:match("^source_hash:%s*(%x+)")
end

--- Whether the front matter of a page still carries the former stamp, a commit (`source_revision`).
---@param text string
---@return boolean
function M.has_former_stamp(text)
  local front = text:match("^%-%-%-\r?\n(.-)\r?\n%-%-%-")
  return front ~= nil and (front:find("\nsource_revision:", 1, true) ~= nil or front:find("^source_revision:") ~= nil)
end

--- The stamp of an English page: the first digits of the SHA-256 of its content, with the line ends normalised to
--- `\n` so that the stamp is the same on every platform.
---@param text string  the content of the English page
---@return string hash
function M.content_hash(text)
  return sha256.hex((text:gsub("\r\n", "\n"))):sub(1, M.LENGTH)
end

--- Classifies one translated page.
---@param stamp string? the stamp of the translation
---@param current string  the hash of the English page as it is now
---@return "ok"|"unstamped"|"stale"
function M.status(stamp, current)
  if not stamp then return "unstamped" end
  if stamp ~= current then return "stale" end
  return "ok"
end

--- Returns the page with its stamp set to `hash`: the `source_hash` line is replaced, or added after the last line of
--- the front matter, and the former `source_revision` line is removed.
---@param text string
---@param hash string
---@return string? text  nil when the page has no front matter
function M.stamp(text, hash)
  local front, rest = text:match("^%-%-%-\r?\n(.-)\r?\n%-%-%-(.*)$")
  if not front then return nil end
  local newline = text:match("^%-%-%-(\r?\n)")
  local lines, found = {}, false
  for line in (front .. "\n"):gmatch("([^\n]*)\n") do
    local bare = line:gsub("\r$", "")
    if bare:match("^source_revision:") then
      -- the former stamp is dropped
    elseif bare:match("^source_hash:") then
      lines[#lines + 1] = "source_hash: " .. hash
      found = true
    else
      lines[#lines + 1] = bare
    end
  end
  if not found then lines[#lines + 1] = "source_hash: " .. hash end
  return "---" .. newline .. table.concat(lines, newline) .. newline .. "---" .. rest
end

return M
