-- check-translations: every French page has an English source and a `source_hash` stamp (the hash of the content of
-- the English page it translates), and the English page has not changed since. The generated French pages of the
-- reference (`error-codes`, `configuration-keys`) are exempt: their generator writes them. The stamp depends on the content only, so
-- a squash merge cannot break it and an uncommitted change of the English page is seen at once. English pages without a
-- translation fall back to English (listed only with --missing).
-- Usage: check-translations [--missing] [--stamp <french page>...]
-- `--stamp` records the current hash of the English source in the given French pages: run it after the page has been
-- updated to match the English one, never before.
local util = require("lib.util")
local translations = require("lib.translations")
local links = require("lib.links")

local TREES = { "website/user", "website/maintainer" }

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

--- Whether a path below a locale directory is a generated page of the reference (`gen-error-codes`,
--- `gen-config-reference`): the generator writes its French page itself, from the same model as the English one, so
--- the page has no `source_hash` to keep and no English source is needed on disk.
local function is_generated_page(rel)
  local name = rel:match("^reference/([^/]+%.md)$")
  return name ~= nil and links.GENERATED_PAGES[name] == true
end

--- The English source of a French page (repository-relative paths), or nil when the path is not one.
local function english_of(rel)
  for _, tree in ipairs(TREES) do
    local prefix = tree .. "/fr/"
    if rel:sub(1, #prefix) == prefix then return tree .. "/en/" .. rel:sub(#prefix + 1) end
  end
  return nil
end

return {
  description = "French pages have an English source and a current source_hash (--missing lists untranslated pages, --stamp records it)",
  run = function(ctx)
    local show_missing, stamping, pages = false, false, {}
    for _, a in ipairs(ctx.args) do
      if a == "--missing" then show_missing = true
      elseif a == "--stamp" then stamping = true
      else pages[#pages + 1] = a end
    end
    local problems = {}
    if stamping then
      if #pages == 0 then return { ok = false, problems = { "--stamp needs the French pages to stamp" } } end
      for _, arg in ipairs(pages) do
        local rel = arg:gsub("\\", "/"):gsub("^%./", "")
        local en_rel = english_of(rel)
        local english = en_rel and read(ctx.root .. "/" .. en_rel)
        local text = read(ctx.root .. "/" .. rel)
        local stamped = english and text and translations.stamp(text, translations.content_hash(english))
        if not stamped then
          problems[#problems + 1] = ("%s: not a French page with an English source and a front matter"):format(arg)
        else
          local f = assert(io.open(ctx.root .. "/" .. rel, "wb"))
          f:write(stamped)
          f:close()
        end
      end
      return { ok = #problems == 0, problems = problems }
    end
    for _, tree in ipairs(TREES) do
      local fr_dir = ctx.root .. "/" .. tree .. "/fr"
      for _, path in ipairs(util.walk(fr_dir, ".md")) do
        local rel = path:sub(#fr_dir + 2)
        local en_rel = tree .. "/en/" .. rel
        if rel ~= "README.md" and rel ~= "glossary-terms.md" and not is_generated_page(rel) then
          local english = read(ctx.root .. "/" .. en_rel)
          if not english then
            problems[#problems + 1] = ("%s/fr/%s: no English source %s"):format(tree, rel, en_rel)
          else
            local text = read(path) or ""
            local status = translations.status(translations.source_hash(text), translations.content_hash(english))
            if status == "unstamped" then
              problems[#problems + 1] = translations.has_former_stamp(text)
                and ("%s/fr/%s: carries a source_revision (a commit); stamp it with --stamp once it matches %s"):format(tree, rel, en_rel)
                or ("%s/fr/%s: no source_hash in the front matter"):format(tree, rel)
            elseif status == "stale" then
              problems[#problems + 1] = ("%s/fr/%s: stale, %s changed since its source_hash"):format(tree, rel, en_rel)
            end
          end
        end
      end
      if show_missing then
        for _, path in ipairs(util.walk(ctx.root .. "/" .. tree .. "/en", ".md")) do
          local rel = path:sub(#ctx.root + #tree + 6)
          if rel ~= "README.md" and not util.exists(ctx.root .. "/" .. tree .. "/fr/" .. rel) then
            problems[#problems + 1] = ("%s/en/%s: not translated (falls back to English)"):format(tree, rel)
          end
        end
      end
    end
    return { ok = #problems == 0, problems = problems }
  end,
}
