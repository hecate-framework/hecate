--- Text of the package-manager manifests of a release: the Homebrew formula (tap `homebrew-hecate`) and the winget
--- manifest. Pure functions of the release version and of the checksums of its archives, so they are tested without
--- network; fetching the checksums and pushing to the tap are steps of `release.yml`.
local M = {}

M.REPOSITORY = "hecate-framework/hecate"

--- The platforms that `release.yml` builds no archive for (`macos-latest` is arm64 only), as `<os>-<arch>`.
M.NOT_BUILT = { ["darwin-x86_64"] = true }

---@param version string `X.Y.Z[pre]-R`, the tag
---@param os string
---@param arch string
---@param ext string?
---@return string
function M.archive_name(version, os, arch, ext)
  return ("hecate-%s-%s-%s.%s"):format(version, os, arch, ext or "tar.gz")
end

---@param version string
---@param archive string
---@return string
function M.url(version, archive)
  return ("https://github.com/%s/releases/download/%s/%s"):format(M.REPOSITORY, version, archive)
end

--- The Homebrew formula. `sums` maps an archive name to its sha256; a platform whose archive has no checksum is
--- reported as a problem, never silently dropped.
---@param version string
---@param sums table<string, string>
---@return string? text
---@return string[] problems
function M.homebrew_formula(version, sums)
  local problems = {}
  local function block(cond, os, arch)
    -- A platform whose archive the release does not build gets no block: no checksum exists, and a formula that names
    -- none for it tells Homebrew that the platform is not supported (an Intel Mac, for now).
    if M.NOT_BUILT[os .. "-" .. arch] then return "" end
    local name = M.archive_name(version, os, arch)
    local sha = sums[name]
    if not sha then
      problems[#problems + 1] = "no checksum for " .. name
      return ""
    end
    return ("  %s do\n    url \"%s\"\n    sha256 \"%s\"\n  end\n"):format(cond, M.url(version, name), sha)
  end
  local body = table.concat({
    "on_macos do\n" .. block("if Hardware::CPU.arm?", "darwin", "aarch64") .. block("if Hardware::CPU.intel?", "darwin", "x86_64") .. "end\n",
    "on_linux do\n" .. block("if Hardware::CPU.arm?", "linux", "aarch64") .. block("if Hardware::CPU.intel?", "linux", "x86_64") .. "end\n",
  }, "\n")
  if #problems > 0 then return nil, problems end
  local indented = body:gsub("[^\n]+", function(l) return "  " .. l end)
  return table.concat({
    "class Hecate < Formula",
    "  desc \"Contract-first web API framework for Lua 5.5\"",
    "  homepage \"https://github.com/" .. M.REPOSITORY .. "\"",
    "  version \"" .. version .. "\"",
    "  license \"MIT\"",
    "",
    indented,
    "  def install",
    "    bin.install \"hecate\"",
    "  end",
    "",
    "  test do",
    "    assert_match \"Hecate\", shell_output(\"#{bin}/hecate version\")",
    "  end",
    "end",
    "",
  }, "\n"), problems
end

--- The winget installer manifest (singleton form is not accepted for new packages: version, installer and locale
--- manifests are separate files). Returns the three files as `{ [file name] = text }`.
---@param version string
---@param sums table<string, string>
---@return table<string, string>? files
---@return string[] problems
function M.winget_manifests(version, sums)
  local archive = M.archive_name(version, "windows", "x86_64", "zip")
  local sha = sums[archive]
  if not sha then return nil, { "no checksum for " .. archive } end
  -- The arm64 installer is listed when the release has one (the checksum of its archive is in `SHA256SUMS`).
  local arm_archive = M.archive_name(version, "windows", "aarch64", "zip")
  local arm = ""
  if sums[arm_archive] then
    arm = "- Architecture: arm64\n  InstallerUrl: " .. M.url(version, arm_archive) .. "\n  InstallerSha256: " .. sums[arm_archive]:upper() .. "\n"
  end
  local id = "HecateFramework.Hecate"
  local head = "PackageIdentifier: " .. id .. "\nPackageVersion: " .. version .. "\n"
  local tail = "ManifestVersion: 1.6.0\n"
  return {
    [id .. ".yaml"] = head .. "DefaultLocale: en-US\n" .. "ManifestType: version\n" .. tail,
    [id .. ".installer.yaml"] = head .. "InstallerType: zip\nNestedInstallerType: portable\n"
      .. "NestedInstallerFiles:\n- RelativeFilePath: hecate.exe\n  PortableCommandAlias: hecate\n"
      .. "Installers:\n- Architecture: x64\n  InstallerUrl: " .. M.url(version, archive) .. "\n  InstallerSha256: "
      .. sha:upper() .. "\n" .. arm .. "ManifestType: installer\n" .. tail,
    [id .. ".locale.en-US.yaml"] = head .. "PackageLocale: en-US\nPublisher: Hecate Framework\n"
      .. "PackageName: Hecate\nLicense: MIT\nShortDescription: Contract-first web API framework for Lua 5.5\n"
      .. "ManifestType: defaultLocale\n" .. tail,
  }, {}
end

return M
