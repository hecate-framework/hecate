-- The request path as the router reads it. `http.Request.path` is raw (OQ-75): this module percent-decodes each
-- segment on its own (RFC 3986 section 2.1, so `%2F` is data and not a separator) and resolves dot segments
-- (RFC 3986 section 5.2.4).
global <const> type, string, tonumber, require, error

local core = require("hecate.core")

--- Splitting, decoding and encoding of URI paths.
---@class hecate.router.paths
local path = {}

local malformed = false

-- The `gsub` callback of `decode`: a `%` must be followed by two hexadecimal digits (RFC 3986 section 2.1).
local function decode_triplet(digits)
  if string.find(digits, "^%x%x$") then return string.char(tonumber(digits, 16)) end
  malformed = true
  return nil
end

-- The decoding of `decode`, with the reason (`malformed_percent_encoding`, `encoded_nul`) instead of an error. `_split`
-- calls it for every segment of every request: it neither raises nor allocates for a failure.
---@param text string
---@return string? decoded
---@return string? reason
function path._decode(text)
  if not string.find(text, "%", 1, true) then
    if string.find(text, "\0", 1, true) then return nil, "encoded_nul" end
    return text
  end
  malformed = false
  local decoded = string.gsub(text, "%%(.?.?)", decode_triplet)
  if malformed then return nil, "malformed_percent_encoding" end
  if string.find(decoded, "\0", 1, true) then return nil, "encoded_nul" end
  ---@cast decoded string
  return decoded
end

-- The error of the raising forms (ADR 0018): the reason is `context.reason`, the detail, when there is one, `context.detail`.
---@param name string
---@param reason string?
---@param level integer
local function refuse(name, reason, level)
  error(core.ArgumentError({ message = "router.path." .. name .. ": " .. (reason or ""), context = { reason = reason } }), level + 1)
end

--- Percent-decodes `text` once (RFC 3986 section 2.1). Raises `hecate.core.ArgumentError` (`context.reason` is
--- `malformed_percent_encoding` or `encoded_nul`) when a `%` is not followed by two hexadecimal digits or when the result
--- holds a NUL byte, and when `text` is not a string (`context.reason` is `not_a_string`). `try_decode` returns nil
--- instead.
---@param text string
---@return string decoded
function path.decode(text)
  if type(text) ~= "string" then refuse("decode", "not_a_string", 2) end
  local decoded, reason = path._decode(text)
  if decoded == nil then refuse("decode", reason, 2) end
  ---@cast decoded string
  return decoded
end

--- `decode` that returns nil, without a reason and without raising, for a text that cannot be decoded (a non-string
--- argument included).
---@param text any
---@return string? decoded
function path.try_decode(text)
  if type(text) ~= "string" then return nil end
  return (path._decode(text))
end

--- Percent-encodes `text`: every byte except the unreserved characters (RFC 3986 section 2.3) becomes `%XX`. With
--- `keep_delimiters`, the sub-delimiters, `:` and `@` stay as they are, which is the rest of a path segment
--- (RFC 3986 section 3.3, `pchar`).
---@param text string
---@param keep_delimiters? boolean
---@return string
function path.encode(text, keep_delimiters)
  local pattern = keep_delimiters and "[^%w%-._~!$&'()*+,;=:@]" or "[^%w%-._~]"
  local encoded = string.gsub(text, pattern, function(byte) return string.format("%%%02X", string.byte(byte)) end)
  return encoded
end

-- The splitting of `split` with the reason (`not_absolute`, `malformed_percent_encoding`, `encoded_nul`) instead of an
-- error, for a valid `trailing_slash` policy: `Router:match` runs it on every request and turns the reason into a
-- status 400. The rules are those of `split`.
---@param raw any
---@param trailing_slash? "strict"|"ignore"
---@return string[]? segments
---@return string? reason
function path._split(raw, trailing_slash)
  if trailing_slash == nil then trailing_slash = "ignore" end
  if type(raw) ~= "string" or string.byte(raw, 1) ~= 47 then return nil, "not_absolute" end
  local out, count = {}, 0
  local position, length = 2, #raw
  local trailing = false -- the last raw segment was a dot segment: the result ends in a slash (RFC 3986 section 5.2.4)
  while true do
    local slash = string.find(raw, "/", position, true)
    local segment = string.sub(raw, position, (slash or length + 1) - 1)
    local decoded, reason = path._decode(segment)
    if decoded == nil then return nil, reason end
    local last = slash == nil
    if decoded == "." then
      trailing = last
    elseif decoded == ".." then
      if count > 0 then out[count] = nil; count = count - 1 end
      trailing = last
    else
      count = count + 1
      out[count] = decoded
      trailing = false
    end
    if last then break end
    position = slash + 1
  end
  if trailing then out[count + 1] = "" end
  if trailing_slash == "ignore" and out[#out] == "" then out[#out] = nil end
  return out
end

local function policy_ok(trailing_slash) return trailing_slash == nil or trailing_slash == "ignore" or trailing_slash == "strict" end

--- Splits a raw path into decoded segments. Each segment is decoded on its own; a segment that is `.` or `..` after
--- decoding is a dot segment (RFC 3986 section 6.2.2.2: `%2E` is `.`) and is resolved before matching, so `..` never
--- climbs above the root. The path `/` gives no segment under the `ignore` policy and one empty segment under `strict`,
--- like every path with a trailing slash (`/a/` gives `a` and an empty segment); `ignore` drops that one segment.
---
--- Raises `hecate.core.ArgumentError` for a path the router refuses (`context.reason` is `not_absolute`,
--- `malformed_percent_encoding` or `encoded_nul`) and for a `trailing_slash` policy other than `"strict"` and
--- `"ignore"` (`context.reason` is `invalid_policy`). `try_split` returns nil instead.
---@param raw string  the path component of the request target, raw
---@param trailing_slash? "strict"|"ignore"  default `"ignore"`, as for `Router`
---@return string[] segments
function path.split(raw, trailing_slash)
  if not policy_ok(trailing_slash) then
    error(core.ArgumentError({
      message = "router.path.split: trailing_slash must be \"strict\" or \"ignore\"", context = { reason = "invalid_policy" },
    }), 2)
  end
  local segments, reason = path._split(raw, trailing_slash)
  if segments == nil then refuse("split", reason, 2) end
  ---@cast segments string[]
  return segments
end

--- `split` that returns nil, without a reason and without raising, for a path the router refuses (a non-string path or
--- an unknown policy included).
---@param raw any
---@param trailing_slash? "strict"|"ignore"
---@return string[]? segments
function path.try_split(raw, trailing_slash)
  if not policy_ok(trailing_slash) then return nil end
  return (path._split(raw, trailing_slash))
end

return path
