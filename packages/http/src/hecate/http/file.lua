-- Sending a file named by untrusted input from inside a root (OQ-168, option 3). The name rules and the real-path
-- check are those of `hecate.reactor.fs.resolve_within`; this module adds the response: type, length, disposition.
global <const> require, type, error, pcall, tostring, string, utf8, math, ipairs

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local Response = require("hecate.http.response")
local problem = require("hecate.http.problem")

--- Sending files from a directory.
---@class hecate.http.file
local file = {}

--- Default bound of a file held in memory: 16 MiB.
file.DEFAULT_MAX_SIZE = 16 * 1024 * 1024

--- Media types by extension (lower case). A text type carries `charset=utf-8`; anything else is `application/octet-stream`.
local TYPES <const> = {
  html = "text/html; charset=utf-8", htm = "text/html; charset=utf-8", css = "text/css; charset=utf-8",
  js = "text/javascript; charset=utf-8", mjs = "text/javascript; charset=utf-8", txt = "text/plain; charset=utf-8",
  md = "text/markdown; charset=utf-8", csv = "text/csv; charset=utf-8", xml = "application/xml",
  json = "application/json", pdf = "application/pdf", zip = "application/zip", gz = "application/gzip",
  png = "image/png", jpg = "image/jpeg", jpeg = "image/jpeg", gif = "image/gif", webp = "image/webp",
  svg = "image/svg+xml", ico = "image/vnd.microsoft.icon", woff = "font/woff", woff2 = "font/woff2",
  wasm = "application/wasm",
}

--- The media type of a file name by its extension.
---@param name string
---@return string
function file.content_type_of(name)
  local extension = name:match("%.([^./]+)$")
  return extension and TYPES[extension:lower()] or "application/octet-stream"
end

--- Tells whether `name` is a safe relative name (see `hecate.reactor.fs.is_safe_name`): the rule for the names written
--- into an archive or under a directory from an untrusted listing, checked before anything is written.
---@param name any
---@return boolean
function file.is_safe_name(name)
  return reactor.fs.is_safe_name(name)
end

---@param kind string
---@param value any
---@return string
local function disposition_value(kind, value)
  if type(value) ~= "string" or value == "" or value:find("[%z\1-\31\127]") or not utf8.len(value) then
    error(core.ArgumentError("hecate.http.file.response: download_as must be a non-empty UTF-8 string without control characters"), 3)
  end
  local fallback = value:gsub(utf8.charpattern, function(char)
    if #char > 1 then return "_" end
    if char == '"' or char == "\\" then return "\\" .. char end
    return char
  end)
  local encoded = value:gsub("[^%w!#$&+%-%.%^_`|~]", function(byte) return string.format("%%%02X", byte:byte()) end)
  return ('%s; filename="%s"; filename*=UTF-8\'\'%s'):format(kind, fallback, encoded)
end

--- Builds the response that sends the file `name` inside `root`. `name` is untrusted (a path parameter, a query value):
--- it is checked by `hecate.reactor.fs.resolve_within` (relative, no `..`, NUL, backslash, colon, Windows device; the
--- real path, symbolic links followed, must stay inside the real root). A name that is refused, a file that does not
--- exist and anything that is not a regular file answer the same `404` problem details response, which names neither
--- the file nor the reason. Any other failure of the file system is raised. The check and the read are two steps
--- (see `resolve_within`): keep `root` out of reach of untrusted writers.
---
--- The response has `Content-Type` (by extension, or `options.content_type`), `Content-Length`,
--- `X-Content-Type-Options: nosniff` and, with `options.download_as`, `Content-Disposition` with `filename` (ASCII
--- fallback) and `filename*` (RFC 8187, UTF-8). The file is read whole: `options.max_size` (default 16 MiB) bounds it,
--- and a larger file raises `hecate.core.ArgumentError` (`context.reason` `too_large`).
---@async
---@param root string  a directory the caller trusts
---@param name string  untrusted, relative, with `/` separators
---@param options? { content_type?: string, download_as?: string, disposition?: "attachment"|"inline", max_size?: integer }
---@return hecate.http.Response
function file.response(root, name, options)
  options = options or {}
  if type(root) ~= "string" or root == "" then
    error(core.ArgumentError("hecate.http.file.response: the root must be a non-empty string"), 2)
  end
  if type(name) ~= "string" then
    error(core.ArgumentError("hecate.http.file.response: the name must be a string"), 2)
  end
  local max_size = options.max_size or file.DEFAULT_MAX_SIZE
  if math.type(max_size) ~= "integer" or max_size < 0 then
    error(core.ArgumentError("hecate.http.file.response: max_size must be a non-negative integer"), 2)
  end
  local disposition = options.disposition or "attachment"
  if disposition ~= "attachment" and disposition ~= "inline" then
    error(core.ArgumentError("hecate.http.file.response: disposition must be 'attachment' or 'inline'"), 2)
  end
  local header = options.download_as ~= nil and disposition_value(disposition, options.download_as) or nil
  local ok, path = pcall(reactor.fs.resolve_within, root, name)
  if not ok then
    local failure = path --[[@as { context: { errno: string } }]]
    local missing = core.is_instance_of(path, core.ArgumentError)
      or (core.is_instance_of(path, reactor.IoError) and (failure.context.errno == "ENOENT" or failure.context.errno == "ENOTDIR"))
    if missing then return problem.response(404) end
    error(path, 0)
  end
  local status = reactor.fs.stat(path)
  if status == nil or status.type ~= "file" then return problem.response(404) end
  if status.size > max_size then
    error(core.ArgumentError({
      message = "hecate.http.file.response: the file is larger than max_size", context = { reason = "too_large", limit = max_size },
    }), 2)
  end
  local content = reactor.fs.read_file(path)
  local response = Response(200, { content = content })
  response.fields:set("Content-Type", options.content_type or file.content_type_of(name))
  response.fields:set("Content-Length", tostring(#content))
  response.fields:set("X-Content-Type-Options", "nosniff")
  if header ~= nil then response.fields:set("Content-Disposition", header) end
  return response
end

return file
