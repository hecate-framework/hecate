-- check-translations: every French page has an English source and a `source_revision` stamp, and the English
-- page has not changed since that revision. English pages without a translation fall back to English (listed only
-- with --missing).
-- Usage: check-translations [--missing]
local util = require("lib.util")
local translations = require("lib.translations")

local QUIET = util.is_windows() and " 2>nul" or " 2>/dev/null"
local TREES = { "website/user", "website/maintainer" }

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local s = f:read("a")
  f:close()
  return s
end

return {
  description = "French pages have an English source and a current source_revision (--missing lists untranslated pages)",
  run = function(ctx)
    local show_missing = false
    for _, a in ipairs(ctx.args) do if a == "--missing" then show_missing = true end end
    local problems = {}
    local function changed_since(en_path)
      return function(revision)
        local _, known = util.capture(("git -C %s cat-file -e %s^{commit}"):format(util.quote(ctx.root), util.quote(revision)) .. QUIET)
        if not known then return nil end
        local _, same = util.capture(("git -C %s diff --quiet %s HEAD -- %s"):format(
          util.quote(ctx.root), util.quote(revision), util.quote(en_path)) .. QUIET)
        return not same
      end
    end
    for _, tree in ipairs(TREES) do
      local fr_dir = ctx.root .. "/" .. tree .. "/fr"
      for _, path in ipairs(util.walk(fr_dir, ".md")) do
        local rel = path:sub(#fr_dir + 2)
        local en_rel = tree .. "/en/" .. rel
        if rel ~= "README.md" and rel ~= "glossary-terms.md" then
          if not util.exists(ctx.root .. "/" .. en_rel) then
            problems[#problems + 1] = ("%s/fr/%s: no English source %s"):format(tree, rel, en_rel)
          else
            local status = translations.status(translations.source_revision(read(path) or ""), changed_since(en_rel))
            if status == "unstamped" then
              problems[#problems + 1] = ("%s/fr/%s: no source_revision in the front matter"):format(tree, rel)
            elseif status == "unknown" then
              problems[#problems + 1] = ("%s/fr/%s: source_revision is not a commit of this repository"):format(tree, rel)
            elseif status == "stale" then
              problems[#problems + 1] = ("%s/fr/%s: stale, %s changed since its source_revision"):format(tree, rel, en_rel)
            end
          end
        end
      end
      if show_missing then
        for _, path in ipairs(util.walk(ctx.root .. "/" .. tree .. "/en", ".md")) do
          local rel = path:sub(#ctx.root + #tree + 7)
          if rel ~= "README.md" and not util.exists(ctx.root .. "/" .. tree .. "/fr/" .. rel) then
            problems[#problems + 1] = ("%s/en/%s: not translated (falls back to English)"):format(tree, rel)
          end
        end
      end
    end
    return { ok = #problems == 0, problems = problems }
  end,
}
