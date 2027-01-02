-- Connection URLs: `scheme://user:password@host:port/database?option=value`.
global <const> require, type, tonumber, tostring, math, string, error

local core = require("hecate.core")
local errors = require("hecate.sql.errors")

--- Connection URL parsing.
---@class hecate.sql.urls
local M = {}

--- The parts of a connection URL.
---@class hecate.sql.Url
---@field scheme string  `postgresql`, `mysql`, `sqlite`, ...
---@field user? string
---@field password? string  never written in an error message or a log record
---@field host? string  without the brackets of an IPv6 literal
---@field port? integer
---@field database? string  the database name; for `sqlite` the file path (`:memory:` for memory)
---@field options table<string, string>  the query string, percent-decoded

local function decode(text) return (text:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end)) end

local function invalid(url, reason, shown)
  -- The URL goes through `redact_url` first: an error never carries a password.
  shown = shown or M.redact_url(url)
  error(errors.InvalidUrlError({ message = "invalid connection URL: " .. reason,
    context = { url = shown, reason = reason } }), 3)
end

--- A query option whose name says that its value is a secret.
local function secret_option(name)
  local lower = decode(name):lower()
  return lower:find("password", 1, true) ~= nil or lower:find("secret", 1, true) ~= nil
    or lower:find("token", 1, true) ~= nil
end

--- Replaces the password of a URL, and the value of a query option that names a password, a secret or a token, by
--- `***`, for messages and logs. The credentials of a URL end at its last `@`, so that a password with an unencoded
--- `/`, `?`, `#` or `@` is hidden too (an `@` further in a URL then hides more than needed). A string that is not a
--- URL is returned as it is when it holds no `@`, and with everything before the last `@` reduced to the scheme
--- otherwise.
--- Complexity: time O(n), space O(n)
--- n length of the string
---@param url string
---@return string
function M.redact_url(url)
  if type(url) ~= "string" then return tostring(url) end
  local scheme, rest = url:match("^([%w+.-]+://)(.*)$")
  if not scheme then
    local tail = url:match("^.*(@.*)$")
    if not tail then return url end
    return (url:match("^[%a][%w+.-]*:") or "") .. "***" .. tail
  end
  local at = rest:match("^.*()@")
  if at then
    local user = rest:sub(1, at - 1):match("^([^:]*):")
    if user then rest = user .. ":***" .. rest:sub(at) end
  end
  rest = rest:gsub("([?&]([^?=&#]*)=)([^&#]*)", function(prefix, name)
    if secret_option(name) then return prefix .. "***" end
    return nil
  end)
  return scheme .. rest
end

--- Parses a connection URL.
---
--- Raises `hecate.sql.InvalidUrlError` (without the password in the message) when the URL is malformed, and when an
--- `@` follows an authority that has none (in the query or the fragment, or in the path behind a `:`): it is the
--- unencoded `/`, `?` or `#` of a password, whose tail would otherwise be read as a database or an option and quoted
--- by an error. Write such a character, and a literal `@` there, percent-encoded.
--- Complexity: time O(n), space O(n)
--- n length of the URL
---@param url string
---@return hecate.sql.Url
function M.parse_url(url)
  if type(url) ~= "string" then
    error(core.ArgumentError("sql.parse_url: expected a string, got " .. type(url)), 2)
  end
  local scheme, rest = url:match("^([%a][%w+.-]*)://(.*)$")
  if not scheme then invalid(url, "expected scheme://...") end
  local result = { scheme = scheme:lower(), options = {} }
  local before_at = rest:match("^[^/?#]*")
  if not before_at:find("@", 1, true) then
    local after = rest:sub(#before_at + 1)
    if after:find("[?#].*@") or (before_at:find(":[^:%]]*$") and before_at ~= ":memory:" and after:find("@", 1, true)) then
      -- which part of the text is secret is not known: none of it is shown
      invalid(url, "percent-encode the password (an @ follows an authority without one)", result.scheme .. "://***")
    end
  end
  local query
  rest, query = rest:match("^([^?#]*)%??([^#]*)")
  local authority, path = rest:match("^([^/]*)(.*)$")
  if authority:find("^:memory:") or authority == "" and path ~= "" then
    -- `sqlite://:memory:` and `sqlite:///path`: no host, the rest is the database.
    result.database = authority ~= "" and authority or decode(path)
  else
    local credentials, hostport = authority:match("^(.*)@(.*)$")
    if not credentials then hostport = authority end
    if credentials then
      local user, password = credentials:match("^([^:]*):(.*)$")
      if user then result.user, result.password = decode(user), decode(password)
      else result.user = decode(credentials) end
      if result.user == "" then result.user = nil end
    end
    local host, port = hostport:match("^%[([^%]]*)%]:?(.*)$")
    if not host then host, port = hostport:match("^([^:]*):?(.*)$") end
    if host == nil then invalid(url, "bad host") end
    if host ~= "" then result.host = decode(host) end
    if port ~= "" then
      local number = port:match("^%d+$") and tonumber(port)
      if not number or number < 1 or number > 65535 then invalid(url, "bad port") end
      result.port = math.tointeger(number)
    end
    if path ~= "" and path ~= "/" then result.database = decode(path:sub(2)) end
    if result.host == nil and result.database == nil then invalid(url, "no host and no database") end
  end
  for pair in query:gmatch("[^&]+") do
    local key, value = pair:match("^([^=]*)=?(.*)$")
    result.options[decode(key)] = decode((value:gsub("%+", " ")))
  end
  return result
end

return M
