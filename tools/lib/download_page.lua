-- The download page of the Hecate website (owner request of 2026-12-05): classifies the assets of a release by
-- platform and renders the whole page as static HTML from a list of releases. The static list is the state of the
-- releases when the site was built, which is always before the release it announces is published: so
-- `website/download/download.js` asks the GitHub API for the releases when the page loads (owner request of
-- 2026-12-15) and renders the same list again from the answer, with the same rules (`M.RULES`, sent to the script).
-- When the request fails (offline, rate limit), the static list stays, with a note. The page works without a script
-- (every asset is listed with its checksum). Pure functions: no I/O, so the tests run them on a fixture.
local M = {}

M.REPOSITORY = "https://github.com/hecate-framework/hecate"

local function arch_name(a)
  if a == "amd64" then return "x86_64" end
  if a == "arm64" then return "aarch64" end
  return a
end

-- { template, os, kind, label }. In a template `*` is any text without `/`, `{arch}` is the architecture, and the
-- other characters stand for themselves. The page turns a template into a Lua pattern (here) and into a regular
-- expression (for the script), so that the build and the browser classify the same names. Names follow the install guide.
M.RULES = {
  { "hecate-*-linux-{arch}.tar.gz", "linux", "archive", "Linux, any distribution (archive)" },
  { "hecate_*_{arch}.deb", "linux", "deb", "Debian, Ubuntu (.deb)" },
  { "hecate-*.{arch}.rpm", "linux", "rpm", "Fedora, RHEL and derivatives (.rpm)" },
  { "hecate-*-{arch}.pkg.tar.zst", "linux", "arch", "Arch Linux (.pkg.tar.zst)" },
  { "hecate-*.{arch}.apk", "linux", "apk", "Alpine Linux (.apk)" },
  { "hecate-*-darwin-{arch}.tar.gz", "macos", "archive", "macOS (archive)" },
  { "hecate-*-windows-{arch}.zip", "windows", "archive", "Windows (zip)" },
}

--- Converts a template to a Lua pattern whose capture is the architecture.
---@param template string
---@return string
function M.to_lua_pattern(template)
  local out, i = { "^" }, 1
  while i <= #template do
    if template:sub(i, i + 5) == "{arch}" then out[#out + 1] = "([%w_]+)"; i = i + 6
    else
      local c = template:sub(i, i)
      out[#out + 1] = c == "*" and "[^/]-" or (c:find("[%^%$%(%)%%%.%[%]%+%-%?]") and "%" .. c or c)
      i = i + 1
    end
  end
  out[#out + 1] = "$"
  return table.concat(out)
end

--- Converts a template to the source of a JavaScript regular expression whose first group is the architecture.
---@param template string
---@return string
function M.to_js_pattern(template)
  local out, i = { "^" }, 1
  while i <= #template do
    if template:sub(i, i + 5) == "{arch}" then out[#out + 1] = "([A-Za-z0-9_]+)"; i = i + 6
    else
      local c = template:sub(i, i)
      out[#out + 1] = c == "*" and "[^/]*?" or (c:find("[%^%$%(%)%.%[%]%+%?%*{}|\\]") and "\\" .. c or c)
      i = i + 1
    end
  end
  out[#out + 1] = "$"
  return table.concat(out)
end

--- Classifies an asset of a release by its name.
---@param name string
---@return { os: string, arch: string, kind: string, label: string }|nil  nil for checksums, keys and other files
function M.classify(name)
  for _, rule in ipairs(M.RULES) do
    local arch = name:match(M.to_lua_pattern(rule[1]))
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


-- The texts of the page, per locale. The script of the page reads the same table from `window.DOWNLOAD_STRINGS`.
M.STRINGS = {
  en = {
    lang = "en", title = "Download | hecate", description = "Download the hecate executable for your platform.",
    home = "../../en/", guide = "../../en/guide/", reference = "../../en/reference/",
    install_guide = "../../en/guide/start/install-hecate/",
    third_party = "../../en/reference/third-party-dependencies/",
    credits_heading = "What hecate stands on",
    credits = 'hecate is built on the work of many people, and <a href="%s">the list of what it depends on, with the licence of each item</a>, is a way to say thank you to them.',
    nav_guide = "Guide", nav_reference = "Reference", nav_download = "Download", nav_label = "Main",
    preview = "Preview built from fake release data: nothing here was published.",
    heading = "Download hecate", intro = "The <code>hecate</code> executable is self-contained: nothing else has to be installed.",
    latest = "Latest release:", published = "Published %s.", other = "Other versions", pre_release = "pre-release",
    none = "No release has been published yet.",
    stale = "The list could not be refreshed from GitHub: it shows the releases known when this page was built. The releases page of the repository is always current.",
    all_releases = "All releases on GitHub",
    after = 'Verify the checksum, put the file on your <code>PATH</code> and run <code>hecate version</code>: the <a href="%s">install guide</a> gives the commands for each platform.',
    after_heading = "After the download",
    package = "Package", architecture = "Architecture", file = "File", size = "Size",
    os = { linux = "Linux", macos = "macOS", windows = "Windows" },
    labels = {
      ["linux/archive"] = "Linux, any distribution (archive)", ["linux/deb"] = "Debian, Ubuntu (.deb)",
      ["linux/rpm"] = "Fedora, RHEL and derivatives (.rpm)", ["linux/arch"] = "Arch Linux (.pkg.tar.zst)",
      ["linux/apk"] = "Alpine Linux (.apk)", ["macos/archive"] = "macOS (archive)", ["windows/archive"] = "Windows (zip)",
    },
    js = {
      recommended = "Recommended for %s%s:", choose = "Choose your distribution…", distribution = "Linux distribution",
      download = "Download %s", no_package = "No package of this kind for your architecture; the archive works on any distribution.",
      no_file = "No file for your system in this release.",
      distros = { deb = "Debian, Ubuntu", rpm = "Fedora, RHEL and derivatives", arch = "Arch Linux", apk = "Alpine Linux", archive = "Other (archive)" },
    },
  },
  fr = {
    lang = "fr", title = "Téléchargement | hecate", description = "Téléchargez l'exécutable hecate pour votre plateforme.",
    home = "../../fr/", guide = "../../fr/guide/", reference = "../../fr/reference/",
    install_guide = "../../fr/guide/start/install-hecate/",
    third_party = "../../fr/reference/third-party-dependencies/",
    credits_heading = "Ce sur quoi hecate repose",
    credits = 'hecate repose sur le travail de nombreuses personnes, et <a href="%s">la liste de ce dont il dépend, avec la licence de chaque élément</a>, est une façon de les remercier.',
    nav_guide = "Guide", nav_reference = "Référence", nav_download = "Téléchargement", nav_label = "Principale",
    preview = "Aperçu construit à partir de fausses données de version : rien de ceci n'a été publié.",
    heading = "Télécharger hecate", intro = "L'exécutable <code>hecate</code> est autonome : rien d'autre n'est à installer.",
    latest = "Dernière version :", published = "Publiée le %s.", other = "Autres versions", pre_release = "préversion",
    none = "Aucune version n'a encore été publiée.",
    stale = "La liste n'a pas pu être actualisée depuis GitHub : elle montre les versions connues à la construction de cette page. La page des versions du dépôt est toujours à jour.",
    all_releases = "Toutes les versions sur GitHub",
    after = 'Vérifiez la somme de contrôle, placez le fichier dans votre <code>PATH</code> et lancez <code>hecate version</code> : le <a href="%s">guide d\'installation</a> donne les commandes de chaque plateforme.',
    after_heading = "Après le téléchargement",
    package = "Paquet", architecture = "Architecture", file = "Fichier", size = "Taille",
    os = { linux = "Linux", macos = "macOS", windows = "Windows" },
    labels = {
      ["linux/archive"] = "Linux, toute distribution (archive)", ["linux/deb"] = "Debian, Ubuntu (.deb)",
      ["linux/rpm"] = "Fedora, RHEL et dérivées (.rpm)", ["linux/arch"] = "Arch Linux (.pkg.tar.zst)",
      ["linux/apk"] = "Alpine Linux (.apk)", ["macos/archive"] = "macOS (archive)", ["windows/archive"] = "Windows (zip)",
    },
    js = {
      recommended = "Recommandé pour %s%s :", choose = "Choisissez votre distribution…", distribution = "Distribution Linux",
      download = "Télécharger %s", no_package = "Aucun paquet de ce type pour votre architecture ; l'archive fonctionne sur toute distribution.",
      no_file = "Aucun fichier pour votre système dans cette version.",
      distros = { deb = "Debian, Ubuntu", rpm = "Fedora, RHEL et dérivées", arch = "Arch Linux", apk = "Alpine Linux", archive = "Autre (archive)" },
    },
  },
}

--- The locales of the page.
M.LOCALES = { "en", "fr" }

-- One section per operating system (a heading and a table), so that the script can turn them into tabs and
-- a reader without it still finds the assets grouped.
local function render_release(release, out, t)
  local base = ("%s/releases/download/%s/"):format(M.REPOSITORY, release.name)
  local rows = M.rows(release)
  for _, os_name in ipairs({ "linux", "macos", "windows" }) do
    local first = true
    for _, row in ipairs(rows) do
      local a, p = row.asset, row.platform
      if p.os == os_name then
        if first then
          out[#out + 1] = ('<section class="panel" data-os="%s"><h3>%s</h3>'):format(os_name, t.os[os_name])
          out[#out + 1] = ('<table class="assets"><thead><tr><th>%s</th><th>%s</th><th>%s</th>'
            .. "<th>%s</th><th>SHA-256</th></tr></thead><tbody>"):format(esc(t.package), esc(t.architecture),
            esc(t.file), esc(t.size))
          first = false
        end
        out[#out + 1] = ('<tr data-os="%s" data-arch="%s" data-kind="%s"><td>%s</td><td>%s</td>'
          .. '<td><a href="%s%s">%s</a></td><td>%s</td><td><code class="sha">%s</code></td></tr>'):format(
          esc(p.os), esc(p.arch), esc(p.kind), esc(t.labels[p.os .. "/" .. p.kind] or p.label), esc(p.arch), esc(base), esc(a.name), esc(a.name),
          size_text(a.size), esc(a.sha256 or ""))
      end
    end
    if not first then out[#out + 1] = "</tbody></table></section>" end
  end
end

--- The jq filter that turns the GitHub releases API (`GET /repos/{owner}/{repo}/releases`) into the lines `parse_tsv`
--- reads: tag, pre-release flag, publication date, asset name, size, SHA-256 (from the `digest` field of the asset).
M.JQ_FILTER = '.[] | select(.draft | not) | . as $r | $r.assets[] | [$r.tag_name, $r.prerelease, ($r.published_at // "")[0:10], '
  .. '.name, .size, ((.digest // "") | sub("^sha256:"; ""))] | @tsv'

--- Reads the tab-separated lines written by `M.JQ_FILTER` (newest release first, as the API returns them).
---@param text string
---@return table[] releases  { name, prerelease, date, assets = { { name, size, sha256 } } }
function M.parse_tsv(text)
  local releases, by_name = {}, {}
  for line in text:gmatch("[^\r\n]+") do
    local fields = {}
    for field in (line .. "\t"):gmatch("([^\t]*)\t") do fields[#fields + 1] = field end
    local tag, pre, date, name, size, digest = table.unpack(fields, 1, 6)
    if tag and tag ~= "" and name and name ~= "" then
      local release = by_name[tag]
      if not release then
        release = { name = tag, prerelease = pre == "true", date = date ~= "" and date or nil, assets = {} }
        by_name[tag] = release
        releases[#releases + 1] = release
      end
      release.assets[#release.assets + 1] = { name = name, size = tonumber(size), sha256 = digest ~= "" and digest or nil }
    end
  end
  return releases
end

--- The latest stable release: the first of the list (newest first) that is not a pre-release.
---@param releases table[]
---@return table|nil
function M.latest_stable(releases)
  for _, r in ipairs(releases) do if not r.prerelease then return r end end
  return nil
end

--- The strings of the script as a JSON object (`<` is escaped so that no text can close the script element).
---@param js table
---@param os_names table
---@return string
function M.js_strings(js, os_names)
  local function q(v) return '"' .. tostring(v):gsub('[\\"]', "\\%0"):gsub("<", "\\u003c"):gsub("\n", "\\n") .. '"' end
  local d = {}
  for _, k in ipairs({ "deb", "rpm", "arch", "apk", "archive" }) do d[#d + 1] = ("%s:%s"):format(q(k), q(js.distros[k])) end
  local o = {}
  for _, k in ipairs({ "linux", "macos", "windows" }) do o[#o + 1] = ("%s:%s"):format(q(k), q(os_names[k])) end
  local fields = {}
  for _, k in ipairs({ "recommended", "choose", "distribution", "download", "no_package", "no_file" }) do
    fields[#fields + 1] = ("%s:%s"):format(q(k), q(js[k]))
  end
  fields[#fields + 1] = "distros:{" .. table.concat(d, ",") .. "}"
  fields[#fields + 1] = "os:{" .. table.concat(o, ",") .. "}"
  return "{" .. table.concat(fields, ",") .. "}"
end

local function json_string(v)
  return '"' .. tostring(v):gsub('[\\"]', "\\%0"):gsub("<", "\\u003c"):gsub("\n", "\\n") .. '"'
end

--- What the script needs to render the releases again from the GitHub API: the endpoint, the classification rules
--- (the same templates as `classify`, as regular expressions), the texts of the table and the order of the rows.
---@param t table  the strings of a locale
---@return string json
function M.live_data(t)
  local rules = {}
  for _, rule in ipairs(M.RULES) do
    rules[#rules + 1] = ("{\"re\":%s,\"os\":%s,\"kind\":%s}"):format(json_string(M.to_js_pattern(rule[1])),
      json_string(rule[2]), json_string(rule[3]))
  end
  local labels = {}
  for _, key in ipairs({ "linux/archive", "linux/deb", "linux/rpm", "linux/arch", "linux/apk", "macos/archive", "windows/archive" }) do
    labels[#labels + 1] = ("%s:%s"):format(json_string(key), json_string(t.labels[key]))
  end
  local words = {}
  for _, key in ipairs({ "latest", "published", "other", "pre_release", "none", "package", "architecture", "file", "size" }) do
    words[#words + 1] = ("%s:%s"):format(json_string(key), json_string(t[key]))
  end
  local api = M.REPOSITORY:gsub("^https://github.com/", "https://api.github.com/repos/") .. "/releases?per_page=100"
  return ("{\"api\":%s,\"repository\":%s,\"rules\":[%s],\"labels\":{%s},\"words\":{%s}}"):format(
    json_string(api), json_string(M.REPOSITORY), table.concat(rules, ","), table.concat(labels, ","), table.concat(words, ","))
end

--- Renders the page.
---@param releases table[]  newest first
---@param preview? boolean  show the banner that says the data is fake
---@param locale? string  `en` (default) or `fr`; each page is written to `<locale>/index.html`
---@return string html
function M.render(releases, preview, locale)
  locale = locale or "en"
  local t = assert(M.STRINGS[locale], "unknown locale " .. locale)
  local up = "../" -- from the page (`<locale>/index.html`) to the directory that holds the assets
  local out = {
    "<!doctype html>", ('<html lang="%s">'):format(t.lang), "<head>", '<meta charset="utf-8">',
    '<meta name="viewport" content="width=device-width, initial-scale=1">',
    ("<title>%s</title>"):format(esc(t.title)),
    ('<meta name="description" content="%s">'):format(esc(t.description)),
    ('<link rel="icon" href="%sassets/brand/favicon.svg">'):format(up),
    ('<link rel="stylesheet" href="%sassets/theme.css">'):format(up),
    ('<link rel="stylesheet" href="%sdownload.css">'):format(up), "</head>",
    '<body class="doc-page">', "<!-- Generated by gen-download-page. Do not edit. -->",
    '<header class="site-header"><div class="header-inner">',
    ('<a class="logo" href="%s" aria-label="hecate">'):format(esc(t.home)),
    ('<img class="logo-light" src="%sassets/brand/hecate-logo-horizontal.svg" alt="" width="160" height="45">'):format(up),
    ('<img class="logo-dark" src="%sassets/brand/hecate-logo-horizontal-on-dark.svg" alt="" width="160" height="45">'):format(up),
    ('</a><span class="header-spacer"></span><nav class="top-nav" aria-label="%s">'):format(esc(t.nav_label)),
    ('<a href="%s">%s</a><a href="%s">%s</a>'):format(esc(t.guide), esc(t.nav_guide), esc(t.reference), esc(t.nav_reference)),
    ('<a href="." aria-current="true">%s</a></nav></div></header>'):format(esc(t.nav_download)),
    '<div class="layout no-sidebar no-outline"><main id="content" tabindex="-1"><div class="doc-grid"><div class="doc">',
    '<article class="doc-content download">',
    preview and ('<p class="notice" role="note">%s</p>'):format(esc(t.preview)) or "",
    ('<h1 class="page-title">%s</h1>'):format(esc(t.heading)), ("<p>%s</p>"):format(t.intro),
    '<section id="recommended" class="recommended" hidden></section>',
  }
  out[#out + 1] = '<div id="releases">'
  local stable = M.latest_stable(releases)
  if stable then
    out[#out + 1] = ('<h2 id="latest">%s <span class="version">%s</span></h2>'):format(esc(t.latest), esc(stable.name))
    if stable.date then out[#out + 1] = ('<p class="date">%s</p>'):format(esc(t.published:format(stable.date))) end
    out[#out + 1] = '<div id="latest-assets">'
    render_release(stable, out, t)
    out[#out + 1] = "</div>"
  else
    out[#out + 1] = ("<p>%s</p>"):format(esc(t.none))
  end
  out[#out + 1] = ('<h2 id="other">%s</h2>'):format(esc(t.other))
  for _, r in ipairs(releases) do
    if r ~= stable then
      out[#out + 1] = ('<details class="release%s"><summary>%s%s</summary>'):format(
        r.prerelease and " prerelease" or "", esc(r.name),
        r.prerelease and (' <span class="badge">%s</span>'):format(esc(t.pre_release)) or "")
      render_release(r, out, t)
      out[#out + 1] = "</details>"
    end
  end
  out[#out + 1] = "</div>"
  out[#out + 1] = ('<p id="live-note" class="date" hidden>%s</p>'):format(esc(t.stale))
  out[#out + 1] = ('<p><a href="%s/releases">%s</a></p>'):format(esc(M.REPOSITORY), esc(t.all_releases))
  out[#out + 1] = ("<h2>%s</h2><p>%s</p>"):format(esc(t.after_heading), t.after:format(esc(t.install_guide)))
  out[#out + 1] = ("<h2>%s</h2><p>%s</p>"):format(esc(t.credits_heading), t.credits:format(esc(t.third_party)))
  out[#out + 1] = '</article></div></div></main></div><footer class="site-footer"><p>hecate</p></footer>'
  out[#out + 1] = ('<script>window.DOWNLOAD_STRINGS = %s;</script>'):format(M.js_strings(t.js, t.os))
  out[#out + 1] = ('<script>window.DOWNLOAD_LIVE = %s;</script>'):format(M.live_data(t))
  out[#out + 1] = ('<script src="%sdownload.js"></script></body></html>'):format(up)
  return table.concat(out, "\n") .. "\n"
end

return M
