-- The download page of the Hecate website (owner request of 2026-12-05): classifies the assets of a release by
-- platform and renders the whole page as static HTML from a list of releases. The page works without a script
-- (every asset is listed with its checksum); `website/download/download.js` only puts the asset of the visitor's
-- platform first. Pure functions: no I/O, so the tests run them on a fixture.
local M = {}

M.REPOSITORY = "https://github.com/hecate-framework/hecate"
M.GUIDE_LINK = "../user/en/guide/start/install-hecate/"

local function arch_name(a)
  if a == "amd64" then return "x86_64" end
  if a == "arm64" then return "aarch64" end
  return a
end

-- { pattern, os, kind, label }: the captures of the pattern are (architecture). Names follow the install guide.
local RULES = {
  { "^hecate%-[^/]-%-linux%-([%w_]+)%.tar%.gz$", "linux", "archive", "Linux, any distribution (archive)" },
  { "^hecate_[^/]-_([%w_]+)%.deb$", "linux", "deb", "Debian, Ubuntu (.deb)" },
  { "^hecate%-[^/]-%.([%w_]+)%.rpm$", "linux", "rpm", "Fedora, RHEL and derivatives (.rpm)" },
  { "^hecate%-[^/]-%-([%w_]+)%.pkg%.tar%.zst$", "linux", "arch", "Arch Linux (.pkg.tar.zst)" },
  { "^hecate%-[^/]-%.([%w_]+)%.apk$", "linux", "apk", "Alpine Linux (.apk)" },
  { "^hecate%-[^/]-%-darwin%-([%w_]+)%.tar%.gz$", "macos", "archive", "macOS (archive)" },
  { "^hecate%-[^/]-%-windows%-([%w_]+)%.zip$", "windows", "archive", "Windows (zip)" },
}

--- Classifies an asset of a release by its name.
---@param name string
---@return { os: string, arch: string, kind: string, label: string }|nil  nil for checksums, keys and other files
function M.classify(name)
  for _, rule in ipairs(RULES) do
    local arch = name:match(rule[1])
    if arch then return { os = rule[2], arch = arch_name(arch), kind = rule[3], label = rule[4] } end
  end
  return nil
end

local ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&#39;" }
local function esc(s) return (tostring(s):gsub("[&<>\"']", ESCAPES)) end

local OS_ORDER = { linux = 1, macos = 2, windows = 3 }
local KIND_ORDER = { archive = 1, deb = 2, rpm = 3, arch = 4, apk = 5 }

--- The downloadable assets of a release (those `classify` knows), ordered by platform.
---@param release table  { name, prerelease, date, assets = { { name, size, sha256 } } }
---@return table[] rows  each asset with its `platform`
function M.rows(release)
  local rows = {}
  for _, asset in ipairs(release.assets or {}) do
    local platform = M.classify(asset.name)
    if platform then rows[#rows + 1] = { asset = asset, platform = platform } end
  end
  table.sort(rows, function(a, b)
    local pa, pb = a.platform, b.platform
    if pa.os ~= pb.os then return OS_ORDER[pa.os] < OS_ORDER[pb.os] end
    if pa.arch ~= pb.arch then return pa.arch < pb.arch end
    return (KIND_ORDER[pa.kind] or 9) < (KIND_ORDER[pb.kind] or 9)
  end)
  return rows
end

local function size_text(bytes)
  if not bytes then return "" end
  return ("%.1f MB"):format(bytes / (1024 * 1024))
end

M.OS_LABELS = { linux = "Linux", macos = "macOS", windows = "Windows" }

-- One section per operating system (a heading and a table), so that the script can turn them into tabs and
-- a reader without it still finds the assets grouped.
local function render_release(release, out)
  local base = ("%s/releases/download/%s/"):format(M.REPOSITORY, release.name)
  local rows = M.rows(release)
  for _, os_name in ipairs({ "linux", "macos", "windows" }) do
    local first = true
    for _, row in ipairs(rows) do
      local a, p = row.asset, row.platform
      if p.os == os_name then
        if first then
          out[#out + 1] = ('<section class="panel" data-os="%s"><h3>%s</h3>'):format(os_name, M.OS_LABELS[os_name])
          out[#out + 1] = ('<table class="assets"><thead><tr><th>Package</th><th>Architecture</th><th>File</th>'
            .. "<th>Size</th><th>SHA-256</th></tr></thead><tbody>")
          first = false
        end
        out[#out + 1] = ('<tr data-os="%s" data-arch="%s" data-kind="%s"><td>%s</td><td>%s</td>'
          .. '<td><a href="%s%s">%s</a></td><td>%s</td><td><code class="sha">%s</code></td></tr>'):format(
          esc(p.os), esc(p.arch), esc(p.kind), esc(p.label), esc(p.arch), esc(base), esc(a.name), esc(a.name),
          size_text(a.size), esc(a.sha256 or ""))
      end
    end
    if not first then out[#out + 1] = "</tbody></table></section>" end
  end
end

--- The latest stable release: the first of the list (newest first) that is not a pre-release.
---@param releases table[]
---@return table|nil
function M.latest_stable(releases)
  for _, r in ipairs(releases) do if not r.prerelease then return r end end
  return nil
end

--- Renders the page.
---@param releases table[]  newest first
---@param preview? boolean  show the banner that says the data is fake
---@return string html
function M.render(releases, preview)
  local out = {
    "<!doctype html>", '<html lang="en">', "<head>", '<meta charset="utf-8">',
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    "<title>Download | hecate</title>",
    '<meta name="description" content="Download the hecate executable for your platform.">',
    '<link rel="icon" href="assets/brand/favicon.svg">',
    '<link rel="stylesheet" href="assets/theme.css">', '<link rel="stylesheet" href="download.css">', "</head>",
    '<body class="doc-page">', "<!-- Generated by gen-download-page. Do not edit. -->",
    '<header class="site-header"><div class="header-inner">',
    '<a class="logo" href="../en/" aria-label="hecate, home">',
    '<img class="logo-light" src="assets/brand/hecate-logo-horizontal.svg" alt="" width="160" height="45">',
    '<img class="logo-dark" src="assets/brand/hecate-logo-horizontal-on-dark.svg" alt="" width="160" height="45">',
    '</a><span class="header-spacer"></span><nav class="top-nav" aria-label="Main">',
    '<a href="../en/guide/">Guide</a><a href="../en/reference/">Reference</a>',
    '<a href="." aria-current="true">Download</a></nav></div></header>',
    '<div class="layout no-sidebar no-outline"><main id="content" tabindex="-1"><div class="doc-grid"><div class="doc">',
    '<article class="doc-content download">',
    preview and '<p class="notice" role="note">Preview built from fake release data: nothing here was published.</p>' or "",
    '<h1 class="page-title">Download hecate</h1>',
    "<p>The <code>hecate</code> executable is self-contained: nothing else has to be installed.</p>",
    '<section id="recommended" class="recommended" hidden></section>',
  }
  local stable = M.latest_stable(releases)
  if stable then
    out[#out + 1] = ('<h2 id="latest">Latest release: <span class="version">%s</span></h2>'):format(esc(stable.name))
    if stable.date then out[#out + 1] = ('<p class="date">Published %s.</p>'):format(esc(stable.date)) end
    out[#out + 1] = '<div id="latest-assets">'
    render_release(stable, out)
    out[#out + 1] = "</div>"
  else
    out[#out + 1] = "<p>No release has been published yet.</p>"
  end
  out[#out + 1] = '<h2 id="other">Other versions</h2>'
  for _, r in ipairs(releases) do
    if r ~= stable then
      out[#out + 1] = ('<details class="release%s"><summary>%s%s</summary>'):format(
        r.prerelease and " prerelease" or "", esc(r.name), r.prerelease and ' <span class="badge">pre-release</span>' or "")
      render_release(r, out)
      out[#out + 1] = "</details>"
    end
  end
  out[#out + 1] = ('<h2>After the download</h2><p>Verify the checksum, put the file on your <code>PATH</code> and run '
    .. '<code>hecate version</code>: the <a href="%s">install guide</a> gives the commands for each platform.</p>'):format(
    esc(M.GUIDE_LINK))
  out[#out + 1] = '</article></div></div></main></div><footer class="site-footer"><p>hecate</p></footer>'
  out[#out + 1] = '<script src="download.js"></script></body></html>'
  return table.concat(out, "\n") .. "\n"
end

return M
