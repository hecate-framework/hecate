local test = require("hecate.test")
local page = require("lib.download_page")
local T = test.Case("DownloadPageTest")

function T:test_classify_every_asset_of_the_install_guide()
  local expected = {
    ["hecate-0.1.0-1-linux-x86_64.tar.gz"] = { "linux", "x86_64", "archive" },
    ["hecate-0.1.0-1-linux-aarch64.tar.gz"] = { "linux", "aarch64", "archive" },
    ["hecate_0.1.0-1_amd64.deb"] = { "linux", "x86_64", "deb" },
    ["hecate_0.1.0-1_arm64.deb"] = { "linux", "aarch64", "deb" },
    ["hecate-0.1.0-1.x86_64.rpm"] = { "linux", "x86_64", "rpm" },
    ["hecate-0.1.0-1-x86_64.pkg.tar.zst"] = { "linux", "x86_64", "arch" },
    ["hecate-0.1.0-r1.x86_64.apk"] = { "linux", "x86_64", "apk" },
    ["hecate-0.1.0-r1.aarch64.apk"] = { "linux", "aarch64", "apk" },
    ["hecate-0.1.0-1-darwin-aarch64.tar.gz"] = { "macos", "aarch64", "archive" },
    ["hecate-0.1.0-1-windows-x86_64.zip"] = { "windows", "x86_64", "archive" },
    ["hecate-0.1.0-1-windows-aarch64.zip"] = { "windows", "aarch64", "archive" },
  }
  for name, want in pairs(expected) do
    local p = assert(page.classify(name), name)
    self:assert_equal(want[1], p.os, name)
    self:assert_equal(want[2], p.arch, name)
    self:assert_equal(want[3], p.kind, name)
  end
end
function T:test_other_files_are_not_downloads()
  for _, name in ipairs({ "SHA256SUMS", "hecate-0.1.0-1-linux-x86_64.tar.gz.sha256", "hecate-release.asc" }) do
    self:assert_equal(nil, page.classify(name), name)
  end
end
function T:test_render_fixture()
  local releases = dofile("website/download/fixture-releases.lua")
  self:assert_equal("0.1.1-1", page.latest_stable(releases).name)
  local html = page.render(releases)
  self:assert_true(html:find("Latest release: <span class=\"version\">0.1.1-1", 1, true) ~= nil)
  self:assert_true(html:find("pre-release", 1, true) ~= nil)
  self:assert_true(html:find("releases/download/0.1.1-1/hecate-0.1.1-1-windows-x86_64.zip", 1, true) ~= nil)
  self:assert_true(html:find("SHA256SUMS", 1, true) == nil, "checksum files are not rows")
end
function T:test_assets_are_grouped_by_operating_system()
  local html = page.render(dofile("website/download/fixture-releases.lua"))
  local linux = html:find('<section class="panel" data-os="linux">', 1, true)
  local macos = html:find('<section class="panel" data-os="macos">', 1, true)
  local windows = html:find('<section class="panel" data-os="windows">', 1, true)
  self:assert_true(linux and macos and windows and linux < macos and macos < windows)
end
function T:test_parse_tsv_groups_assets_by_release_in_order()
  local text = table.concat({
    "0.2.0-1\ttrue\t2027-02-01\thecate-0.2.0-1-windows-x86_64.zip\t100\tabc",
    "0.2.0-1\ttrue\t2027-02-01\tSHA256SUMS\t10\t",
    "0.1.0-1\tfalse\t2027-01-01\thecate-0.1.0-1-linux-x86_64.tar.gz\t200\tdef",
  }, "\n") .. "\n"
  local releases = page.parse_tsv(text)
  self:assert_equal(2, #releases)
  self:assert_equal("0.2.0-1", releases[1].name)
  self:assert_true(releases[1].prerelease)
  self:assert_equal(2, #releases[1].assets)
  self:assert_equal(nil, releases[1].assets[2].sha256)
  self:assert_equal("2027-01-01", releases[2].date)
  self:assert_equal("0.1.0-1", page.latest_stable(releases).name)
  self:assert_equal(200, releases[2].assets[1].size)
end
function T:test_french_page_uses_french_texts_and_the_parent_assets()
  local html = page.render(dofile("website/download/fixture-releases.lua"), false, "fr")
  self:assert_true(html:find('<html lang="fr">', 1, true) ~= nil)
  self:assert_true(html:find("Dernière version :", 1, true) ~= nil)
  self:assert_true(html:find('href="../assets/theme.css"', 1, true) ~= nil)
  self:assert_true(html:find("Fedora, RHEL et dérivées (.rpm)", 1, true) ~= nil)
  self:assert_true(html:find("../../fr/guide/start/install-hecate/", 1, true) ~= nil)
  self:assert_true(html:find("Preview built", 1, true) == nil)
end
function T:test_both_pages_link_to_the_third_party_dependencies_with_a_thank_you()
  local releases = dofile("website/download/fixture-releases.lua")
  local en = page.render(releases, false, "en")
  self:assert_true(en:find('href="../../en/reference/third-party-dependencies/"', 1, true) ~= nil)
  self:assert_true(en:find("thank you", 1, true) ~= nil)
  local fr = page.render(releases, false, "fr")
  self:assert_true(fr:find('href="../../fr/reference/third-party-dependencies/"', 1, true) ~= nil)
  self:assert_true(fr:find("remercier", 1, true) ~= nil)
end
function T:test_script_strings_cannot_close_the_script_element()
  local js = page.STRINGS.en.js
  local out = page.js_strings({ recommended = "a</script>b", choose = "c", distribution = "d", download = "e",
    no_package = "f", no_file = "g", distros = js.distros }, page.STRINGS.en.os)
  self:assert_true(out:find("</script", 1, true) == nil)
end
function T:test_render_escapes_and_handles_no_release()
  self:assert_true(page.render({}):find("No release has been published yet", 1, true) ~= nil)
  local html = page.render({ { name = "<x>", assets = {} } })
  self:assert_true(html:find("<x>", 1, true) == nil)
end
function T:test_templates_become_a_lua_pattern_and_a_javascript_regular_expression()
  self:assert_equal("^hecate%-[^/]-%-linux%-([%w_]+)%.tar%.gz$", page.to_lua_pattern("hecate-*-linux-{arch}.tar.gz"))
  self:assert_equal("^hecate-[^/]*?-linux-([A-Za-z0-9_]+)\\.tar\\.gz$", page.to_js_pattern("hecate-*-linux-{arch}.tar.gz"))
  self:assert_equal("^hecate_[^/]*?_([A-Za-z0-9_]+)\\.deb$", page.to_js_pattern("hecate_*_{arch}.deb"))
end
function T:test_the_page_is_rendered_again_from_the_github_api_by_its_script()
  local html = page.render(dofile("website/download/fixture-releases.lua"))
  self:assert_true(html:find('<div id="releases">', 1, true) ~= nil, "the region that the script replaces")
  self:assert_true(html:find("window.DOWNLOAD_LIVE = ", 1, true) ~= nil)
  self:assert_true(html:find("https://api.github.com/repos/hecate-framework/hecate/releases?per_page=100", 1, true) ~= nil)
  self:assert_true(html:find('id="live-note" class="date" hidden', 1, true) ~= nil, "the note shown when the request fails")
  local live = page.live_data(page.STRINGS.fr)
  self:assert_true(live:find("Dernière version", 1, true) ~= nil, "the words come from the locale of the page")
  local count = select(2, live:gsub('"re":', ""))
  self:assert_equal(#page.RULES, count, "one regular expression per rule")
  self:assert_true(live:find("<", 1, true) == nil, "nothing can close the script element")
end
return require("hecate.core").finalise(T)
