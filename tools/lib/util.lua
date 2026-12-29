-- Shared helpers for repository tasks. Standard library only.
local M = {}

local is_windows = package.config:sub(1, 1) == "\\"

--- Returns true when running on Windows.
---@return boolean
function M.is_windows() return is_windows end

--- Runs a command and returns its trimmed standard output and success flag.
---@param cmd string
---@return string output
---@return boolean ok
function M.capture(cmd)
  if is_windows and cmd:find('^"') then cmd = '"' .. cmd .. '"' end
  local p = io.popen(cmd, "r")
  if not p then return "", false end
  local out = p:read("a")
  local ok = p:close()
  return (out:gsub("%s+$", "")), ok == true
end

--- Quotes a string as one shell argument (POSIX single quotes, Windows double quotes).
---@param s string
---@return string
function M.quote(s)
  if is_windows then return '"' .. s:gsub("/", "\\"):gsub('"', '""') .. '"' end
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

--- The command that runs the system's own `tar` (bsdtar). On Windows a `tar` found first on PATH may be another
--- program: Git for Windows' GNU tar misreads `C:` as a remote host and cannot read a zip, so the one of System32 is
--- named. `windows` and `system_root` are injectable so that the choice is testable on every platform.
---@param windows? boolean   defaults to the running platform
---@param system_root? string   defaults to %SystemRoot%
---@return string command   ready to put at the start of a shell command line
function M.tar_command(windows, system_root)
  if windows == nil then windows = is_windows end
  if not windows then return "tar" end
  local root = system_root or os.getenv("SystemRoot") or "C:\\Windows"
  return '"' .. (root .. "\\System32\\tar.exe"):gsub('"', '""') .. '"'
end

--- Returns the path of the running Lua interpreter.
---@return string
function M.interpreter() return arg and arg[-1] or "lua" end

--- Returns true when the path is an existing directory.
---@param path string
---@return boolean
function M.is_dir(path)
  -- `cd /d` in the child `cmd` fails for a missing path and for a file (the older `if exist "dir\nul"` test was false for an existing
  -- directory that holds files, on the Windows CI runners)
  local cmd = is_windows and ('cd /d "%s"'):format((path:gsub("/", "\\")))
    or ("test -d %s"):format(M.quote(path))
  local ok = os.execute(cmd .. (is_windows and " >nul 2>&1" or " >/dev/null 2>&1"))
  return ok == true
end

--- Creates a directory and its parents.
---@param path string
---@return boolean
function M.mkdir(path)
  local cmd = is_windows and ("mkdir %s >nul 2>&1"):format(M.quote(path)) or ("mkdir -p %s"):format(M.quote(path))
  return os.execute(cmd) == true
end

--- Creates a new, empty directory `<base>/<prefix>-<time>-<random>` (and `base`) and returns its path, or nil. A
--- repository task keeps its scratch files under `.hecate/` (git-ignored) rather than in the system temporary directory,
--- where `os.tmpname()` leaves a file behind and its name is predictable.
---@param base string
---@param prefix string
---@return string?
function M.make_temp_dir(base, prefix)
  for _ = 1, 10 do
    local path = ("%s/%s-%d-%d"):format(base, prefix, os.time(), math.random(1, 1 << 30))
    if not M.exists(path) and M.mkdir(path) then return path end
  end
  return nil
end

--- Removes a directory and everything under it (no error when it is absent).
---@param path string
---@return boolean
function M.remove_tree(path)
  if path == "" or path == "/" or path == "." then return false end
  local cmd = is_windows and ("rmdir /s /q %s >nul 2>&1"):format(M.quote(path)) or ("rm -rf %s"):format(M.quote(path))
  return os.execute(cmd) == true
end

--- Lists the entries of a directory (names only), sorted.
---@param dir string
---@return string[]
function M.list_dir(dir)
  local cmd = is_windows and ("dir /b %s 2>nul"):format(M.quote(dir)) or ("ls -1 %s 2>/dev/null"):format(M.quote(dir))
  local out = M.capture(cmd)
  local names = {}
  for name in out:gmatch("[^\r\n]+") do names[#names + 1] = name end
  table.sort(names)
  return names
end

--- Returns true when a file or directory exists.
---@param path string
---@return boolean
function M.exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return M.is_dir(path)
end

--- Recursively lists files under dir whose name ends with suffix (paths keep dir as prefix).
---@param dir string
---@param suffix string
---@return string[]
function M.walk(dir, suffix)
  local files = {}
  local function visit(d)
    for _, name in ipairs(M.list_dir(d)) do
      local path = d .. "/" .. name
      if M.is_dir(path) then visit(path)
      elseif suffix == "" or name:sub(-#suffix) == suffix then files[#files + 1] = path end
    end
  end
  visit(dir)
  return files
end

--- The JSON `null` of `decode_json`.
M.null = setmetatable({}, { __name = "null" })

local ARRAY = { __name = "array" }
local OBJECT = { __name = "object" }

--- Marks a table as a JSON array, so that `M.json` writes `[]` when it is empty.
---@param list table
---@return table
function M.array(list)
  return setmetatable(list, ARRAY)
end

--- Minimal JSON encoder for reports (arrays, objects with string keys, scalars).
---@param v any
---@return string
function M.json(v)
  local t = type(v)
  if t == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c)
      local map = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }
      return map[c] or ("\\u%04x"):format(c:byte())
    end) .. '"'
  elseif t == "table" then
    if v == M.null then return "null" end
    local meta = getmetatable(v)
    if meta ~= OBJECT and (#v > 0 or meta == ARRAY or next(v) == nil) then
      local parts = {}
      for i, x in ipairs(v) do parts[i] = M.json(x) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do parts[i] = M.json(k) .. ":" .. M.json(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return tostring(v)
end

local ESCAPES = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
local LITERALS = { ["true"] = true, ["false"] = false, ["null"] = M.null }

--- Minimal strict JSON decoder, for the reports that tools read. `null` is `util.null`; arrays and objects are tables, and
--- an array stays one when `M.json` writes it back (`util.array` marks it).
---@param text string
---@return any value nil when the text is not one JSON value
---@return string? problem
function M.decode_json(text)
  local position = 1
  local function fail(what)
    error({ problem = ("%s at byte %d"):format(what, position) }, 0)
  end
  local function skip()
    position = text:find("[^ \t\r\n]", position) or #text + 1
  end
  local function hex()
    local digits = text:match("^\\u(%x%x%x%x)", position)
    if not digits then fail("invalid escape") end
    position = position + 6
    return assert(math.tointeger(tonumber(digits, 16)))
  end
  local function string_value()
    position = position + 1
    local parts = {}
    while true do
      local stop = text:find('[%c"\\]', position)
      if not stop then fail("unterminated string") end
      parts[#parts + 1] = text:sub(position, stop - 1)
      position = assert(stop)
      local c = text:sub(position, position)
      if c == '"' then
        position = position + 1
        return table.concat(parts)
      end
      if c ~= "\\" then fail("control character in a string") end
      local letter = text:sub(position + 1, position + 1)
      if ESCAPES[letter] then
        parts[#parts + 1] = ESCAPES[letter]
        position = position + 2
      else
        local code = hex()
        if code >= 0xD800 and code <= 0xDBFF then code = 0x10000 + (code - 0xD800) * 0x400 + (hex() - 0xDC00) end
        parts[#parts + 1] = utf8.char(code)
      end
    end
  end
  local value
  local function collection(closing, depth, read_item)
    position = position + 1
    skip()
    if text:sub(position, position) == closing then
      position = position + 1
      return
    end
    while true do
      read_item(depth)
      skip()
      local c = text:sub(position, position)
      position = position + 1
      if c == closing then return end
      if c ~= "," then fail("expected , or " .. closing) end
      skip()
    end
  end
  function value(depth)
    if depth > 100 then fail("too deeply nested") end
    skip()
    local c = text:sub(position, position)
    if c == '"' then return string_value() end
    if c == "[" then
      local list = M.array({})
      collection("]", depth, function() list[#list + 1] = value(depth + 1) end)
      return list
    end
    if c == "{" then
      local object = setmetatable({}, OBJECT)
      collection("}", depth, function()
        if text:sub(position, position) ~= '"' then fail("expected a name") end
        local name = string_value()
        skip()
        if text:sub(position, position) ~= ":" then fail("expected :") end
        position = position + 1
        object[name] = value(depth + 1)
      end)
      return object
    end
    local word = text:match("^%a+", position)
    if word and LITERALS[word] ~= nil then
      position = position + #word
      return LITERALS[word]
    end
    local number = text:match("^-?%d+%.?%d*[eE]?[+-]?%d*", position)
    if number and tonumber(number) and not number:find("^-?0%d") then
      position = position + #number
      return tonumber(number)
    end
    fail("unexpected character")
  end
  local ok, result = pcall(function()
    local first = value(1)
    skip()
    if position <= #text then fail("text after the value") end
    return first
  end)
  if ok then return result end
  return nil, type(result) == "table" and result.problem or tostring(result)
end

return M
