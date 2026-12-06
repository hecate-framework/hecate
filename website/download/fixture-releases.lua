-- FAKE release data for the preview of the download page: nothing here was ever published.
-- Names follow the assets of a release (website/user/en/guide/start/install-hecate.md).
local function assets(v, rev)
  local list = {
    { "hecate-%s-%s-linux-x86_64.tar.gz", 31.2 }, { "hecate-%s-%s-linux-aarch64.tar.gz", 30.4 },
    { "hecate_%s-%s_amd64.deb", 29.0 }, { "hecate_%s-%s_arm64.deb", 28.3 },
    { "hecate-%s-%s.x86_64.rpm", 29.1 }, { "hecate-%s-%s.aarch64.rpm", 28.4 },
    { "hecate-%s-%s-x86_64.pkg.tar.zst", 22.0 },
    { "hecate-%s-r%s.x86_64.apk", 27.5 }, { "hecate-%s-r%s.aarch64.apk", 26.9 },
    { "hecate-%s-%s-darwin-aarch64.tar.gz", 29.8 },
    { "hecate-%s-%s-windows-x86_64.zip", 33.0 }, { "hecate-%s-%s-windows-aarch64.zip", 32.1 },
  }
  local out = {}
  for i, a in ipairs(list) do
    local digest = ("%064x"):format(i * 7919 + #v * 104729)
    out[#out + 1] = { name = a[1]:format(v, rev), size = math.floor(a[2] * 1024 * 1024), sha256 = digest }
  end
  out[#out + 1] = { name = "SHA256SUMS", size = 1024, sha256 = ("0"):rep(64) }
  return out
end
return {
  { name = "0.2.0-rc1-1", prerelease = true, date = "2027-02-10", assets = assets("0.2.0-rc1", 1) },
  { name = "0.1.1-1", date = "2027-01-20", assets = assets("0.1.1", 1) },
  { name = "0.1.0-2", date = "2027-01-08", assets = assets("0.1.0", 2) },
  { name = "0.1.0-1", date = "2027-01-05", assets = assets("0.1.0", 1) },
}
