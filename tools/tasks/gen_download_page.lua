-- gen-download-page: writes the download page of the website (owner request of 2026-12-05).
-- Usage: gen-download-page (--fixture | --from-github | --from-tsv <file>) [--out <dir>]
-- `--from-github` reads the published releases of the repository from the GitHub API (needs `curl` and `jq`; the
-- `GITHUB_TOKEN` variable, when set, authenticates the request); `--from-tsv` reads the lines that the jq filter of
-- `lib/download_page.lua` writes; `--fixture` builds the preview from the FAKE releases of
-- website/download/fixture-releases.lua. The output (default website/dist/user/download) is git-ignored.
-- The list written here is the state of the releases at the build, always before the release that the page announces is
-- published: the script of the page (website/download/download.js) asks the GitHub API again when the page loads and
-- renders the list from the answer; this list is what stays when that request fails.
local util = require("lib.util")
local page = require("lib.download_page")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local function github_releases(ctx)
  local token = os.getenv("GITHUB_TOKEN")
  local header = token and token ~= "" and ('-H "Authorization: Bearer ' .. token .. '" ') or ""
  local url = page.REPOSITORY:gsub("^https://github.com/", "https://api.github.com/repos/") .. "/releases?per_page=100"
  local command = ("curl -fsSL %s-H \"Accept: application/vnd.github+json\" \"%s\" | jq -r '%s'"):format(
    header, url, page.JQ_FILTER)
  local pipe = io.popen(command, "r")
  if not pipe then return nil, "cannot run curl and jq" end
  local text = pipe:read("a")
  local ok = pipe:close()
  if not ok then return nil, "the GitHub releases request failed (curl and jq are required)" end
  return page.parse_tsv(text)
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

return {
  description = "write the download page of the website (--fixture for the preview, --out <dir>)",
  run = function(ctx)
    local source, tsv, out = nil, nil, ctx.root .. "/website/dist/user/download"
    local i = 1
    while i <= #ctx.args do
      local a = ctx.args[i]
      if a == "--fixture" or a == "--from-github" then source = a
      elseif a == "--from-tsv" then source = a; i = i + 1; tsv = ctx.args[i]
      elseif a == "--out" then i = i + 1; out = ctx.args[i]
      else return { ok = false, problems = { "unknown argument " .. a } } end
      i = i + 1
    end
    if not source or (source == "--from-tsv" and not tsv) then
      return { ok = false, problems = { "pass --fixture, --from-github or --from-tsv <file>" } }
    end
    local src = ctx.root .. "/website/download"
    local releases, problem
    if source == "--fixture" then releases = dofile(src .. "/fixture-releases.lua")
    elseif source == "--from-tsv" then releases = page.parse_tsv(read(tsv))
    else releases, problem = github_releases(ctx) end
    if not releases then return { ok = false, problems = { problem } } end
    util.mkdir(out)
    for _, locale in ipairs(page.LOCALES) do
      util.mkdir(out .. "/" .. locale)
      write(("%s/%s/index.html"):format(out, locale), page.render(releases, source == "--fixture", locale))
    end
    write(out .. "/index.html", '<!doctype html><meta charset="utf-8"><meta http-equiv="refresh" content="0; url=en/">'
      .. '<link rel="canonical" href="en/"><title>hecate</title><a href="en/">hecate</a>\n')
    -- The theme of the documentation site (CSS, fonts, logos), copied next to the page so that it looks like the site.
    local theme = ctx.root .. "/packages/doc/src/hecate/doc/theme/assets"
    for _, dir in ipairs({ "assets/fonts", "assets/brand" }) do util.mkdir(out .. "/" .. dir) end
    write(out .. "/assets/theme.css", read(theme .. "/theme.css"))
    for _, sub in ipairs({ "fonts", "brand" }) do
      for _, name in ipairs(util.list_dir(theme .. "/" .. sub)) do
        if name:match("%.woff2$") or name:match("%.svg$") then
          write(("%s/assets/%s/%s"):format(out, sub, name), read(theme .. "/" .. sub .. "/" .. name))
        end
      end
    end
    write(out .. "/download.css", read(src .. "/download.css"))
    write(out .. "/download.js", read(src .. "/download.js"))
    return { ok = true, problems = {}, output = "wrote " .. out }
  end,
}
