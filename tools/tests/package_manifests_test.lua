local test = require("hecate.test")
local pm = require("lib.package_manifests")
local T = test.Case("PackageManifestsTest")

local V = "0.1.0-1"
local function sums()
  local s = {}
  for _, p in ipairs({ { "darwin", "aarch64" }, { "darwin", "x86_64" }, { "linux", "aarch64" }, { "linux", "x86_64" } }) do
    s[pm.archive_name(V, p[1], p[2])] = ("%s%s"):format(p[1], p[2]):rep(8):sub(1, 64)
  end
  s[pm.archive_name(V, "windows", "x86_64", "zip")] = ("ab"):rep(32)
  return s
end

function T:test_the_formula_names_each_platform_archive_and_checksum()
  local text, problems = pm.homebrew_formula(V, sums())
  self:assert_equal(0, #problems)
  text = assert(text)
  self:assert_true(text:find("hecate-0.1.0-1-darwin-aarch64.tar.gz", 1, true) ~= nil)
  self:assert_true(text:find("releases/download/0.1.0-1/", 1, true) ~= nil)
  self:assert_true(text:find("linuxx86_64", 1, true) ~= nil)
  self:assert_true(text:find("bin.install \"hecate\"", 1, true) ~= nil)
end

function T:test_a_missing_checksum_is_a_problem_not_a_gap()
  local s = sums()
  s[pm.archive_name(V, "linux", "aarch64")] = nil
  local text, problems = pm.homebrew_formula(V, s)
  self:assert_equal(nil, text)
  self:assert_true(problems[1]:find("linux-aarch64", 1, true) ~= nil)
end

function T:test_the_formula_has_no_block_for_an_intel_mac_whose_archive_is_not_built()
  -- The release builds the macOS archive for arm64 only (`macos-latest`): no checksum of darwin-x86_64 exists, and the
  -- formula must not ask for one (the first release, 0.1.0rc2, failed on it).
  local s = sums()
  s[pm.archive_name(V, "darwin", "x86_64")] = nil
  local text, problems = pm.homebrew_formula(V, s)
  self:assert_equal(0, #problems, table.concat(problems, "\n"))
  text = assert(text)
  self:assert_true(text:find("darwin-aarch64", 1, true) ~= nil)
  self:assert_true(text:find("darwin-x86_64", 1, true) == nil, text)
  self:assert_true(text:find("Hardware::CPU.intel?", 1, true) ~= nil, "Linux Intel stays")
  local arm = sums()
  arm[pm.archive_name(V, "darwin", "aarch64")] = nil
  self:assert_equal(nil, (pm.homebrew_formula(V, arm)), "a missing macOS arm64 checksum is still a problem")
end

function T:test_winget_writes_three_manifests_with_an_uppercase_digest()
  local files, problems = pm.winget_manifests(V, sums())
  self:assert_equal(0, #problems)
  files = assert(files)
  local installer = files["HecateFramework.Hecate.installer.yaml"]
  self:assert_true(installer:find(("AB"):rep(32), 1, true) ~= nil)
  self:assert_true(installer:find("hecate-0.1.0-1-windows-x86_64.zip", 1, true) ~= nil)
  self:assert_true(files["HecateFramework.Hecate.yaml"] ~= nil)
  self:assert_true(files["HecateFramework.Hecate.locale.en-US.yaml"] ~= nil)
end

function T:test_winget_lists_the_arm64_installer_when_the_release_has_one()
  local without = assert(pm.winget_manifests(V, sums()))
  self:assert_true(without["HecateFramework.Hecate.installer.yaml"]:find("Architecture: arm64", 1, true) == nil)
  local s = sums()
  s[pm.archive_name(V, "windows", "aarch64", "zip")] = ("cd"):rep(32)
  local installer = assert(pm.winget_manifests(V, s))["HecateFramework.Hecate.installer.yaml"]
  self:assert_true(installer:find("Architecture: arm64", 1, true) ~= nil)
  self:assert_true(installer:find("hecate-0.1.0-1-windows-aarch64.zip", 1, true) ~= nil)
  self:assert_true(installer:find(("CD"):rep(32), 1, true) ~= nil)
end

function T:test_winget_without_the_windows_checksum_fails()
  local files, problems = pm.winget_manifests(V, {})
  self:assert_equal(nil, files)
  self:assert_equal(1, #problems)
end

return require("hecate.core").finalise(T)
