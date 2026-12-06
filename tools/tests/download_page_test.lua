local test = require("harness.test")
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
function T:test_render_escapes_and_handles_no_release()
  self:assert_true(page.render({}):find("No release has been published yet", 1, true) ~= nil)
  local html = page.render({ { name = "<x>", assets = {} } })
  self:assert_true(html:find("<x>", 1, true) == nil)
end
return T
