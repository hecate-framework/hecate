-- gen-download-page: writes the download page of the website (owner request of 2026-12-05).
-- Usage: gen-download-page [--fixture] [--out <dir>]
-- `--fixture` builds the preview from the FAKE releases of website/download/fixture-releases.lua (the only source
-- until the real data source lands). The output (default website/dist/user/download) is git-ignored.
local util = require("lib.util")
local page = require("lib.download_page")

local function read(path)
  local f = assert(io.open(path, "rb"))
  local s = f:read("a")
  f:close()
  return s
end

local function write(path, text)
  local f = assert(io.open(path, "wb"))
  f:write(text)
  f:close()
end

return {
  description = "write the download page of the website (--fixture for the preview, --out <dir>)",
  run = function(ctx)
    local fixture, out = false, ctx.root .. "/website/dist/user/download"
    local i = 1
    while i <= #ctx.args do
      local a = ctx.args[i]
      if a == "--fixture" then fixture = true
      elseif a == "--out" then i = i + 1; out = ctx.args[i]
      else return { ok = false, problems = { "unknown argument " .. a } } end
      i = i + 1
    end
    if not fixture then
      return { ok = false, problems = { "no real data source yet: pass --fixture to build the preview" } }
    end
    local src = ctx.root .. "/website/download"
    local releases = dofile(src .. "/fixture-releases.lua")
    util.mkdir(out)
    write(out .. "/index.html", page.render(releases, true))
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
