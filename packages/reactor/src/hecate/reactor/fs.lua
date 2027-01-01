-- File-system operations as suspending calls over libuv's asynchronous file API
-- (concurrency.md, "Blocking work"). Failures raise `hecate.reactor.IoError`.
global <const> type, error, require, table, pcall, tostring

local core = require("hecate.core")
local uv = require("luv")
local uv_call = require("hecate.reactor.internal.uv_call")

local CHUNK = 64 * 1024

--- File-system operations that suspend instead of blocking the reactor.
---@class hecate.reactor.fs
local fs = {}

---@param name string
---@param value any
local function require_path(name, value)
  if type(value) ~= "string" then
    error(core.ArgumentError(("%s: expects a path string, got %s"):format(name, type(value))), 3)
  end
  if value:find("\0", 1, true) then -- libuv would truncate the path at the NUL
    error(core.ArgumentError(("%s: the path contains a NUL byte"):format(name)), 3)
  end
end

--- Closes `fd` after a read or a write. A failure of the close is raised only when the operation
--- succeeded: the first error is the one the caller sees.
---@async
---@param qualified string
---@param path string
---@param fd integer
---@param operation_ok boolean
---@param operation_error any
local function close_after(qualified, path, fd, operation_ok, operation_error)
  local closed, close_error = pcall(uv_call.request, qualified, "close " .. path, function(cb) return uv.fs_close(fd, cb) end)
  if not operation_ok then error(operation_error, 0) end
  if not closed then error(close_error, 0) end
end

--- Reads a whole file.
---@async
---@param path string
---@return string
function fs.read_file(path)
  require_path("reactor.fs.read_file", path)
  local fd = uv_call.request("reactor.fs.read_file", "open " .. path, function(cb) return uv.fs_open(path, "r", 438, cb) end)
  local parts, offset = {}, 0
  local ok, err = pcall(function()
    while true do
      local chunk = uv_call.request("reactor.fs.read_file", "read " .. path, function(cb) return uv.fs_read(fd, CHUNK, offset, cb) end)
      if chunk == nil or #chunk == 0 then return end
      parts[#parts + 1] = chunk
      offset = offset + #chunk
    end
  end)
  close_after("reactor.fs.read_file", path, fd, ok, err)
  return table.concat(parts)
end

--- Writes `data` to a file, creating or truncating it.
---@async
---@param path string
---@param data string
function fs.write_file(path, data)
  require_path("reactor.fs.write_file", path)
  if type(data) ~= "string" then
    error(core.ArgumentError(("reactor.fs.write_file: expects a string, got %s"):format(type(data))), 2)
  end
  local fd = uv_call.request("reactor.fs.write_file", "open " .. path, function(cb) return uv.fs_open(path, "w", 438, cb) end)
  local ok, err = pcall(function()
    local offset = 0
    while offset < #data do
      local written = uv_call.request("reactor.fs.write_file", "write " .. path, function(cb)
        return uv.fs_write(fd, data:sub(offset + 1), offset, cb)
      end)
      offset = offset + written
    end
  end)
  close_after("reactor.fs.write_file", path, fd, ok, err)
end

--- Returns the status of a path (`type`, `size`, `mtime`, ...), or nil if it does not exist. A path
--- below something that is not a directory (`ENOTDIR`) does not exist either, so it returns nil too.
---@async
---@param path string
---@return table?
function fs.stat(path)
  require_path("reactor.fs.stat", path)
  uv_call.begin("reactor.fs.stat")
  local missing = false
  local ok, result = pcall(uv_call.request, "reactor.fs.stat", "stat " .. path, function(cb) return uv.fs_stat(path, cb) end)
  if ok then return result end
  if core.is_instance_of(result, uv_call.IoError) and (result.context.errno == "ENOENT" or result.context.errno == "ENOTDIR") then
    missing = true
  end
  if missing then return nil end
  error(result, 0)
end

--- The canonical absolute path of an existing path: symbolic links are followed and `.` and `..` segments are resolved
--- (libuv `fs_realpath`). Raises `IoError` when the path does not exist (`context.errno` is `ENOENT`).
---@async
---@param path string
---@return string
function fs.realpath(path)
  require_path("reactor.fs.realpath", path)
  return uv_call.request("reactor.fs.realpath", "realpath " .. path, function(cb) return uv.fs_realpath(path, cb) end)
end

--- Windows device names, which name a device whatever the extension (`CON`, `con.txt`, `COM1.log`).
local DEVICES <const> = { CON = true, PRN = true, AUX = true, NUL = true, ["CONIN$"] = true, ["CONOUT$"] = true }

--- What follows `COM` or `LPT` in a device name: a digit, or a superscript 1, 2 or 3 (UTF-8).
local PORTS <const> = { ["\u{B9}"] = true, ["\u{B2}"] = true, ["\u{B3}"] = true }
for digit = 0, 9 do PORTS[tostring(digit)] = true end

---@param segment string
---@return boolean
local function is_device(segment)
  -- The trailing spaces of the stem do not count; `.*[^ ]` trims them in linear time (`[ ]+$` would be quadratic).
  local stem = segment:match("^[^.]*"):upper():match("^.*[^ ]") or ""
  if DEVICES[stem] then return true end
  local family = stem:sub(1, 3)
  return (family == "COM" or family == "LPT") and PORTS[stem:sub(4)] == true
end

--- Why `name` is not a safe relative name, or nil when it is (the rules of `resolve_within`, without touching the file system).
---@param name string
---@return string? reason
local function unsafe_reason(name)
  if name == "" then return "empty" end
  if name:find("\0", 1, true) then return "a NUL byte" end
  if name:find("\\", 1, true) then return "a backslash" end
  if name:find(":", 1, true) then return "a colon" end
  if name:sub(1, 1) == "/" then return "absolute" end
  for segment in name:gmatch("[^/]+") do
    if segment == ".." then return "a '..' segment" end
    if segment ~= "." and (segment:find("[. ]$") or is_device(segment)) then return "a segment Windows reads otherwise" end
  end
  return nil
end

--- Tells whether `name` passes the name rules of `resolve_within`: relative, no NUL byte, backslash or colon, no `..`
--- segment, no segment Windows reads as a device or that ends with a dot or a space. It is the rule for a name taken
--- from an archive or any untrusted listing before it is written under a directory; it does not touch the file system.
--- Complexity: time O(n), space O(n)
--- n length of `name` in bytes
---@param name any
---@return boolean
function fs.is_safe_name(name)
  return type(name) == "string" and unsafe_reason(name) == nil
end

---@param qualified string
---@param root any
---@param name any
local function check_within_arguments(qualified, root, name)
  if type(root) ~= "string" or root == "" then
    error(core.ArgumentError(("%s: the root must be a non-empty string, got %s"):format(qualified, type(root))), 3)
  end
  if type(name) ~= "string" then
    error(core.ArgumentError(("%s: the name must be a string, got %s"):format(qualified, type(name))), 3)
  end
  local reason = unsafe_reason(name)
  if reason then
    error(core.ArgumentError({
      message = ("%s: unsafe name (%s)"):format(qualified, reason), context = { reason = "unsafe_name", detail = reason },
    }), 3)
  end
end

--- Resolves `name` inside the directory `root` and returns the real path, or raises. `name` is untrusted (a request
--- parameter, a name read from an archive): it must be relative, hold no NUL byte, backslash or colon, no `..` segment,
--- no segment that Windows reads as a device (`CON`, `NUL`, `COM1`, ...) or that ends with a dot or a space; otherwise
--- `ArgumentError` with `context.reason` `unsafe_name`. The path is then made real (symbolic links followed) and
--- checked against the real `root`: a link that leaves it raises `ArgumentError` with `context.reason` `outside_root`.
--- A file that does not exist raises `IoError` (`ENOENT`). The check and the later open are two steps: a link swapped
--- between them (by another process able to write inside `root`) defeats the check, so keep `root` out of reach of
--- untrusted writers; `read_file_within` narrows the gap but cannot close it.
--- Complexity: time O(n), space O(n)
--- n combined length of `root`, `name` and the returned path, in bytes
---@async
---@param root string  a directory the caller trusts
---@param name string  untrusted, relative, with `/` separators
---@return string path  the real path of the file
function fs.resolve_within(root, name)
  check_within_arguments("reactor.fs.resolve_within", root, name)
  local real_root = fs.realpath(root)
  local real = fs.realpath(real_root .. "/" .. name)
  local base, path = real_root:gsub("\\", "/"):gsub("/+$", ""), real:gsub("\\", "/")
  if path:sub(1, #base + 1) ~= base .. "/" then
    error(core.ArgumentError({
      message = "reactor.fs.resolve_within: the name resolves outside the root", context = { reason = "outside_root" },
    }), 2)
  end
  return real
end

--- Reads the file `name` inside `root` (see `resolve_within` for the rules and the limit of the check).
--- Complexity: time O(n + s), space O(n + s)
--- n combined length of `root`, `name` and the real path, in bytes
--- s size of the file in bytes
---@async
---@param root string
---@param name string
---@return string
function fs.read_file_within(root, name)
  return fs.read_file(fs.resolve_within(root, name))
end

--- Removes a file.
---@async
---@param path string
function fs.remove(path)
  require_path("reactor.fs.remove", path)
  uv_call.request("reactor.fs.remove", "unlink " .. path, function(cb) return uv.fs_unlink(path, cb) end)
end

--- Creates a directory.
---@async
---@param path string
function fs.mkdir(path)
  require_path("reactor.fs.mkdir", path)
  uv_call.request("reactor.fs.mkdir", "mkdir " .. path, function(cb) return uv.fs_mkdir(path, 511, cb) end)
end

--- Removes an empty directory.
---@async
---@param path string
function fs.rmdir(path)
  require_path("reactor.fs.rmdir", path)
  uv_call.request("reactor.fs.rmdir", "rmdir " .. path, function(cb) return uv.fs_rmdir(path, cb) end)
end

--- Lists the entries of a directory as `{ name = string, type = string }` records.
---@async
---@param path string
---@return { name: string, type: string }[]
function fs.list(path)
  require_path("reactor.fs.list", path)
  local handle = uv_call.request("reactor.fs.list", "scandir " .. path, function(cb) return uv.fs_scandir(path, cb) end)
  local entries = {}
  while true do
    local name, kind = uv.fs_scandir_next(handle)
    if name == nil then
      -- `fs_scandir_next` returns nil alone at the end of the list, and nil and an error when the scan failed.
      if kind ~= nil then uv_call.fail("reactor.fs.list", "scandir " .. path, tostring(kind)) end
      break
    end
    entries[#entries + 1] = { name = name, type = kind }
  end
  return entries
end

return fs
