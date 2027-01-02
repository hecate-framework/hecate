-- Sending a file named by untrusted input from inside a root (OQ-168, option 3). The name rules and the real-path
-- check are those of `hecate.reactor.fs.resolve_within`; this module adds the response: type, length, disposition.
global <const> require, type, error, pcall, pairs, tostring, string, utf8, math

local core = require("hecate.core")
local reactor = require("hecate.reactor")
local Response = require("hecate.http.response")
local problem = require("hecate.http.problem")
local option_text = require("hecate.http.options")

--- Sending files from a directory.
---@class hecate.http.file
local file = {}

---@class hecate.http.FileResponseOptions
---@field content_type? string  the media type; default by extension
---@field download_as? string  the name offered to the client, UTF-8; adds `Content-Disposition`
---@field disposition? "attachment"|"inline"  with `download_as` only; default `attachment`
---@field max_size? integer  bytes; default 16 MiB
---@field allow_hidden? boolean  serve a name with a segment that starts with a dot (`.env`, `.git/config`); default false: it answers 404

--- The errors of the file system that a name alone can provoke: they answer 404 like a missing file. The others (`EIO`,
--- `EMFILE`, ...) are failures of the server and are raised.
local NAME_ERRORS <const> = {
  ENOENT = true, ENOTDIR = true, ENAMETOOLONG = true, ELOOP = true, EACCES = true, EINVAL = true, EISDIR = true,
}

--- Longest name accepted, in bytes; a longer one answers 404 without touching the file system.
local MAX_NAME <const> = 4096

local ACTIVE <const> = { html = true, htm = true, svg = true, js = true, mjs = true, xml = true }

--- The media types a browser runs as script; any `+xml` type too.
local ACTIVE_TYPES <const> = {
  ["text/html"] = true, ["text/javascript"] = true, ["application/javascript"] = true, ["application/x-javascript"] = true,
  ["text/ecmascript"] = true, ["application/ecmascript"] = true, ["application/xml"] = true, ["text/xml"] = true,
}

local KNOWN <const> = { content_type = true, download_as = true, disposition = true, max_size = true, allow_hidden = true }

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
--- Complexity: time O(n), space O(n)
--- n length of `name` in bytes
---@param name string
---@return string
function file.content_type_of(name)
  local extension = name:match("%.([^./]+)$")
  return extension and TYPES[extension:lower()] or "application/octet-stream"
end

--- Tells whether the file is of a type that runs script, by the extension of its name or by the media type sent.
---@param name string
---@param content_type string
---@return boolean
local function is_active(name, content_type)
  local extension = name:match("%.([^./]+)$")
  if extension ~= nil and ACTIVE[extension:lower()] then return true end
  local essence = content_type:match("^ *([^; ]*)"):lower()
  return ACTIVE_TYPES[essence] == true or essence:sub(-4) == "+xml"
end

--- Tells whether the real `path` has a segment below `root` that starts with a dot.
---@async
---@param root string
---@param path string  a real path inside `root`
---@return boolean
local function hidden_below(root, path)
  local base = reactor.fs.realpath(root):gsub("\\", "/"):gsub("/+$", "")
  return path:gsub("\\", "/"):sub(#base + 1):find("/%.") ~= nil
end

---@param kind string
---@param value any
---@return string
local function disposition_value(kind, value)
  if type(value) ~= "string" or value == "" or value:find("[%z\1-\31\127]") or not utf8.len(value) then
    error(core.ArgumentError("http.file.response: download_as must be a non-empty UTF-8 string without control characters"), 3)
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
--- real path, symbolic links followed, must stay inside the real root). A name with a segment that starts with a dot (`.env`),
--- or a Windows short name (`ENV~1`) that leads to one, answers 404 unless `options.allow_hidden`. A name that is refused, a file that does not
--- exist (or a name the file system rejects: too long, a loop, no access) and anything that is not a regular file answer the same `404` problem details response, which names neither
--- the file nor the reason. Any other failure of the file system is raised, a `root` that does not resolve included. The check and the read are two steps
--- (see `resolve_within`): keep `root` out of reach of untrusted writers.
---
--- The response has `Content-Type` (by extension, or `options.content_type`), `Content-Length`,
--- `X-Content-Type-Options: nosniff`, `Content-Security-Policy: sandbox; default-src 'none'` for the types that run script (html, svg, js, xml; by the extension of the name or by the media type sent) and, with `options.download_as`, `Content-Disposition` with `filename` (ASCII
--- fallback) and `filename*` (RFC 8187, UTF-8). Text types carry `charset=utf-8`, a claim about the encoding of the file; `svg` is sent as `image/svg+xml`, which can run script when displayed inline: send untrusted uploads as attachments. `disposition` needs `download_as`. The file is read whole: `options.max_size` (default 16 MiB) bounds it,
--- and a larger file raises `hecate.core.IoError` (`context.reason` `too_large`), which the kernel answers with a 500 and a log entry.
--- Complexity: time O(n + s), space O(n + s)
--- n combined length of `root`, `name` and the option strings, in bytes
--- s size of the file in bytes (at most `max_size`)
---@async
---@param root string  a directory the caller trusts
---@param name string  untrusted, relative, with `/` separators
---@param options? hecate.http.FileResponseOptions
---@return hecate.http.Response
function file.response(root, name, options)
  options = options or {}
  if type(options) ~= "table" then error(core.ArgumentError("http.file.response: options must be a table"), 2) end
  for key in pairs(options) do
    if not KNOWN[key] then error(core.ArgumentError(option_text.unknown("http.file.response", key, KNOWN)), 2) end
  end
  if options.content_type ~= nil and (type(options.content_type) ~= "string" or options.content_type == "" or options.content_type:find("[%z\1-\31\127]")) then
    error(core.ArgumentError("http.file.response: content_type must be a non-empty string without control characters"), 2)
  end
  if options.disposition ~= nil and options.download_as == nil then
    error(core.ArgumentError("http.file.response: disposition needs download_as"), 2)
  end
  if type(root) ~= "string" or root == "" then
    error(core.ArgumentError("http.file.response: the root must be a non-empty string"), 2)
  end
  if type(name) ~= "string" then
    error(core.ArgumentError("http.file.response: the name must be a string"), 2)
  end
  local max_size = options.max_size or file.DEFAULT_MAX_SIZE
  if math.type(max_size) ~= "integer" or max_size < 0 then
    error(core.ArgumentError("http.file.response: max_size must be a non-negative integer"), 2)
  end
  local disposition = options.disposition or "attachment"
  if disposition ~= "attachment" and disposition ~= "inline" then
    error(core.ArgumentError("http.file.response: disposition must be 'attachment' or 'inline'"), 2)
  end
  local header = options.download_as ~= nil and disposition_value(disposition, options.download_as) or nil
  if #name > MAX_NAME then return problem.response(404) end
  if options.allow_hidden ~= true and (name:find("^%.[^/]") or name:find("/%.[^/]") or name:find("^%.%.")) then
    return problem.response(404)
  end
  local ok, path = pcall(reactor.fs.resolve_within, root, name)
  if not ok then
    local failure = path --[[@as { context: { errno?: string, reason?: string } }]]
    if core.is_instance_of(path, core.ArgumentError) and (failure.context.reason == "unsafe_name" or failure.context.reason == "outside_root") then
      return problem.response(404)
    end
    if core.is_instance_of(path, reactor.IoError) and NAME_ERRORS[failure.context.errno] then
      reactor.fs.realpath(root) -- a root that does not resolve is a failure of the server, not a missing file
      return problem.response(404)
    end
    error(path, 0)
  end
  -- NTFS gives `.env` a short name such as `ENV~1`, which the rule on the name above does not see.
  if options.allow_hidden ~= true and name:find("~%d") and hidden_below(root, path) then return problem.response(404) end
  local status = reactor.fs.stat(path) --[[@as { type: string, size: integer }?]]
  if status == nil or status.type ~= "file" then return problem.response(404) end
  if status.size > max_size then
    error(core.IoError({
      message = "http.file.response: the file is larger than max_size", context = { reason = "too_large", limit = max_size },
    }), 2)
  end
  local content = reactor.fs.read_file(path)
  if #content > max_size then -- the file grew between the check and the read
    error(core.IoError({ message = "http.file.response: the file is larger than max_size", context = { reason = "too_large", limit = max_size } }), 2)
  end
  local response = Response(200, { content = content })
  local content_type = options.content_type or file.content_type_of(name)
  response.fields:set("Content-Type", content_type)
  response.fields:set("Content-Length", tostring(#content))
  response.fields:set("X-Content-Type-Options", "nosniff")
  if is_active(name, content_type) then
    response.fields:set("Content-Security-Policy", "sandbox; default-src 'none'")
  end
  if header ~= nil then response.fields:set("Content-Disposition", header) end
  return response
end

return file
