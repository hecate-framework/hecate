--- SPDX 2.3 software bill of materials of a release (JSON), built from plain data.
local util = require("lib.util")

local M = {}

local function spdx_id(name) return "SPDXRef-Package-" .. name:gsub("[^%w%.%-]", "-") end

--- The package fields of a rockspec text: name, licence and the `hecate-*` dependencies.
---@param text string
---@return { name: string, license: string?, depends: string[] }?
function M.parse_rockspec(text)
  local name = text:match('\npackage%s*=%s*"([^"]+)"') or text:match('^package%s*=%s*"([^"]+)"')
  if not name then return nil end
  local depends = {}
  local block = text:match("\ndependencies%s*=%s*(%b{})") or ""
  for dep in block:gmatch('"(hecate[%w%-]*)[%s"]') do depends[#depends + 1] = dep end
  return { name = name, license = text:match('\n%s*license%s*=%s*"([^"]+)"'), depends = depends }
end

--- The registry crates of a `Cargo.lock`: name, version and checksum, in file order (path and git sources are not crates
--- of a registry and are left out).
---@param text string
---@return { name: string, version: string, checksum: string? }[]
function M.parse_cargo_lock(text)
  local crates = {}
  for block in ("\n" .. text):gmatch("\n%[%[package%]%]\n(.-)\n\n") do
    local name, version = block:match('name = "([^"]+)"'), block:match('version = "([^"]+)"')
    if name and version and (block:match('source = "([^"]+)"') or ""):find("^registry%+") then
      crates[#crates + 1] = { name = name, version = version, checksum = block:match('checksum = "(%x+)"') }
    end
  end
  return crates
end

--- The third-party C library recorded by a `VENDORED.md`: name (title `# Vendored: <name>`), version, licence, upstream.
---@param text string
---@return { name: string, version: string, license: string?, upstream: string? }?
function M.parse_vendored(text)
  local name = text:match("^#%s*Vendored:%s*([^\n]-)%s*\n") or text:match("\n#%s*Vendored:%s*([^\n]-)%s*\n")
  local version = text:match("\n%- Version:%s*([^%s`]+)")
  if not name or not version then return nil end
  return {
    name = name,
    version = version,
    license = text:match("\n%- License:%s*([%w%.%-%+]+)"),
    upstream = text:match("\n%- Upstream:%s*<([^>]+)>"),
  }
end

--- The SPDX document of a release.
---@param release { version: string, date: string, packages: { name: string, license: string?, depends: string[], external?: { kind: "crate"|"c", name: string, version: string, license?: string, checksum?: string, upstream?: string }[] }[] }
---@return table document
function M.document(release)
  local packages, relationships = {}, {}
  local sorted = { table.unpack(release.packages) }
  table.sort(sorted, function(a, b) return a.name < b.name end)
  local known, seen = {}, {}
  for _, p in ipairs(sorted) do known[p.name] = true end
  local function external_id(e) return spdx_id(("%s-%s-%s"):format(e.kind, e.name, e.version)) end
  for _, p in ipairs(sorted) do
    packages[#packages + 1] = {
      SPDXID = spdx_id(p.name),
      name = p.name,
      versionInfo = release.version,
      downloadLocation = "https://github.com/hecate-framework/" .. p.name,
      filesAnalyzed = false,
      licenseConcluded = p.license or "NOASSERTION",
      licenseDeclared = p.license or "NOASSERTION",
      copyrightText = "NOASSERTION",
    }
    relationships[#relationships + 1] = {
      spdxElementId = "SPDXRef-DOCUMENT", relationshipType = "DESCRIBES", relatedSpdxElement = spdx_id(p.name),
    }
    local deps = { table.unpack(p.depends) }
    table.sort(deps)
    for _, d in ipairs(deps) do
      if known[d] then
        relationships[#relationships + 1] = {
          spdxElementId = spdx_id(p.name), relationshipType = "DEPENDS_ON", relatedSpdxElement = spdx_id(d),
        }
      end
    end
  end
  for _, p in ipairs(sorted) do
    local externals = { table.unpack(p.external or {}) }
    table.sort(externals, function(a, b) return external_id(a) < external_id(b) end)
    for _, e in ipairs(externals) do
      local id = external_id(e)
      if not seen[id] then
        seen[id] = true
        local purl = e.kind == "crate" and ("pkg:cargo/%s@%s"):format(e.name, e.version) or nil
        packages[#packages + 1] = {
          SPDXID = id,
          name = e.name,
          versionInfo = e.version,
          downloadLocation = e.upstream or (e.kind == "crate" and ("https://crates.io/crates/" .. e.name) or "NOASSERTION"),
          filesAnalyzed = false,
          checksums = e.checksum and { { algorithm = "SHA256", checksumValue = e.checksum } } or nil,
          externalRefs = purl and { { referenceCategory = "PACKAGE-MANAGER", referenceType = "purl", referenceLocator = purl } } or nil,
          licenseConcluded = e.license or "NOASSERTION",
          licenseDeclared = e.license or "NOASSERTION",
          copyrightText = "NOASSERTION",
        }
      end
      relationships[#relationships + 1] = {
        spdxElementId = spdx_id(p.name), relationshipType = "CONTAINS", relatedSpdxElement = id,
      }
    end
  end
  return {
    spdxVersion = "SPDX-2.3",
    dataLicense = "CC0-1.0",
    SPDXID = "SPDXRef-DOCUMENT",
    name = "hecate-" .. release.version,
    documentNamespace = "https://github.com/hecate-framework/hecate/sbom/" .. release.version,
    creationInfo = { created = release.date .. "T00:00:00Z", creators = { "Tool: hecate-tools" } },
    packages = packages,
    relationships = relationships,
  }
end

--- The document as JSON text.
---@param release table
---@return string
function M.encode(release) return util.json(M.document(release)) .. "\n" end

return M
