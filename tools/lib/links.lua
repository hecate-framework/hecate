-- Internal Markdown link checking (pure functions; file access is injected).
local M = {}

--- Lower case of one code point, for the scripts of the site (ASCII, Latin-1 Supplement, Latin Extended-A, Greek and
--- Cyrillic basic ranges): the generator lowercases every character.
---@param code integer
---@return integer
local function lower_code(code)
  if code >= 0x41 and code <= 0x5A then return code + 32 end
  if (code >= 0xC0 and code <= 0xDE and code ~= 0xD7) then return code + 32 end
  if code >= 0x100 and code <= 0x17F and code ~= 0x130 and code ~= 0x138 and code ~= 0x149 and code ~= 0x178 then
    if (code >= 0x139 and code <= 0x148) or (code >= 0x179 and code <= 0x17E) then
      if code % 2 == 1 then return code + 1 end
      return code
    end
    if code % 2 == 0 then return code + 1 end
    return code
  end
  if code == 0x178 then return 0xFF end
  if code >= 0x391 and code <= 0x3A9 then return code + 32 end
  if code >= 0x410 and code <= 0x42F then return code + 32 end
  if code >= 0x400 and code <= 0x40F then return code + 80 end
  return code
end

--- Heading slug, as the generator computes it (`slug` in `packages/doc/native/src/lib.rs`): lower case, control
--- characters dropped, white space (including the no-break spaces) turned into `-`, ASCII punctuation other than `-` and
--- `_` dropped, letters of any script kept, runs of `-` collapsed, leading and trailing `-` trimmed, `section` when
--- nothing is left.
---@param heading string
---@return string
function M.slug(heading)
  local out = {}
  local valid = utf8.len(heading)
  if not valid then return (heading:lower():gsub("`", ""):gsub("[^%w%s_%-]", ""):gsub("%s", "-")) end
  for _, code in utf8.codes(heading) do
    code = lower_code(code)
    if code < 0x20 or (code >= 0x7F and code <= 0x9F) then
      -- control character: dropped
    elseif code == 0x20 or code == 0xA0 or code == 0x202F or code == 0x2009 or code == 0x3000 or (code >= 0x2000 and code <= 0x200A) then
      out[#out + 1] = "-"
    elseif code == 0x2D or code == 0x5F or code >= 0x80 then
      out[#out + 1] = utf8.char(code)
    elseif (code >= 0x30 and code <= 0x39) or (code >= 0x61 and code <= 0x7A) then
      out[#out + 1] = string.char(code)
    end
  end
  local slug = table.concat(out):gsub("%-+", "-"):gsub("^%-", ""):gsub("%-$", "")
  if slug == "" then return "section" end
  return slug
end

--- Returns the set of anchors defined by the headings of a Markdown text (a trailing `{#id}`
--- sets the identifier, as in hecate.doc).
---@param text string
---@return table<string, boolean>
function M.anchors(text)
  local set, seen, fenced = {}, {}, false
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    if line:match("^%s*```") or line:match("^%s*~~~") then fenced = not fenced
    elseif not fenced then
      local h = line:match("^#+%s+(.-)%s*#*%s*$")
      local custom = h and h:match("{#([%w_%-%.:]+)}%s*$")
      if custom then
        -- `## Title {#id}`: the explicit identifier of hecate.doc (a heading of the generated reference).
        set[custom] = true
      elseif h then
        local base = M.slug((h:gsub("%[([^%]]*)%]%([^)]*%)", "%1")))
        local n = seen[base] or 0
        seen[base] = n + 1
        set[n == 0 and base or (base .. "-" .. n)] = true
      end
    end
  end
  return set
end

--- Extracts internal link targets (path, fragment, line) from a Markdown text.
---@param text string
---@return { path: string, fragment: string?, line: integer }[]
function M.extract(text)
  local links, fenced, n = {}, false, 0
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    n = n + 1
    if line:match("^%s*```") or line:match("^%s*~~~") then fenced = not fenced
    elseif not fenced then
      local stripped = line:gsub("`[^`]*`", "")
      for target in stripped:gmatch("%]%(([^)%s]+)[^)]*%)") do
        if not target:match("^%a[%w+.-]*:") and not target:match("^//") then
          local path, frag = target:match("^([^#]*)#?(.*)$")
          links[#links + 1] = { path = path, fragment = frag ~= "" and frag or nil, line = n }
        end
      end
    end
  end
  return links
end

--- Whether a missing target is a page of the generated code reference that is not generated
--- here: `website/<tree>/<locale>/reference/<package>/...` with no `<package>` directory (git-ignored,
--- produced by `gen-reference`), or a missing page of `GENERATED_PAGES` (`gen-error-codes`,
--- `gen-config-reference`); the strict site build checks these links.
---@param target string  repository-relative path of the link target
---@param exists fun(path: string): boolean
---@return boolean
function M.is_ungenerated_reference(target, exists)
  local base = target:match("^(website/[^/]+/[^/]+/reference/[^/]+)/")
  if base ~= nil then return not exists(base) end
  -- The generated documents of the maintainer site (`gen-maintainer-docs`, git-ignored).
  -- Written for any locale: a translated page links to them, and the site falls back to the English page.
  local locale_page = target:match("^website/maintainer/[^/]+/(.+)$")
  if locale_page ~= nil and (locale_page:find("^architecture/") or locale_page:find("^adr/") or locale_page:find("^reviews/")
    or locale_page == "roadmap.md" or locale_page == "open-questions.md") then
    return not exists(target)
  end
  local page = target:match("^website/[^/]+/[^/]+/reference/([^/]+%.md)$")
  return page ~= nil and M.GENERATED_PAGES[page] == true and not exists(target)
end

--- Resolves a link between the two sites of the website (OQ-144): a browser-relative URL that climbs out of the tree
--- of its page into the other one, such as `../../../../maintainer/en/explanation/architecture-and-layers/`.
--- The page is served at `<tree>/<locale>/<page id>/` (an `index.md` at its directory), so the link is read from there.
--- Returns the repository path of the target page without extension (`.md` or `/index.md` is to be tried), or nil
--- when the link is not a link to the other tree (or to another locale of the same tree).
---@param from string  repository-relative path of the page holding the link
---@param href string  the link path as written (no fragment)
---@return string?
function M.cross_tree_target(from, href)
  local tree, locale, id = from:match("^website/(%a+)/([^/]+)/(.*)%.md$")
  if tree == nil or (tree ~= "user" and tree ~= "maintainer") then return nil end
  if href:sub(-1) ~= "/" then return nil end
  local parts = { tree, locale }
  local page = id:gsub("/?index$", "")
  for seg in page:gmatch("[^/]+") do parts[#parts + 1] = seg end
  for seg in href:gmatch("[^/]+") do
    if seg == ".." then
      if #parts == 0 then return nil end
      parts[#parts] = nil
    elseif seg ~= "." then parts[#parts + 1] = seg end
  end
  local other = parts[1]
  if (other ~= "user" and other ~= "maintainer") or #parts < 3 then return nil end
  -- Another tree, or the same tree in another locale (a French page may link to an English page not yet translated).
  if other == tree and parts[2] == locale then return nil end
  return "website/" .. table.concat(parts, "/")
end

--- Whether a link between the two trees points at the download page, which `gen-download-page` writes next to the user
--- site (`website/<tree>/download/<locale>/`) and which is not in the checkout.
---@param target string  repository-relative path returned by `cross_tree_target`
---@return boolean
function M.is_download_page(target)
  return target:match("^website/%a+/download/") ~= nil
end

--- The single pages of the reference that are generated and git-ignored (gen-error-codes, gen-config-reference).
---@type table<string, boolean>
M.GENERATED_PAGES = { ["error-codes.md"] = true, ["configuration-keys.md"] = true }

return M
