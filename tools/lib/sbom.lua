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

--- The SPDX document of a release.
---@param release { version: string, date: string, packages: { name: string, license: string?, depends: string[] }[] }
---@return table document
function M.document(release)
  local packages, relationships = {}, {}
  local sorted = { table.unpack(release.packages) }
  table.sort(sorted, function(a, b) return a.name < b.name end)
  local known = {}
  for _, p in ipairs(sorted) do known[p.name] = true end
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
