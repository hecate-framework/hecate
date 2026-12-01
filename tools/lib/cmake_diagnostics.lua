-- What to print when a CMake configure or build fails: CMake's own error output is a summary, and the reason is in
-- `CMakeFiles/CMakeError.log` and `CMakeOutput.log` of the build directory. A failure that is seen once on a CI runner and
-- never again can only be explained from that log, so the task that ran CMake adds it to its own failure report.
local util = require("lib.util")

local M = {}

local MAX_BYTES = 4096 -- of one log: a log with no line break must not flood the report

--- The last `lines` lines of the file at `path` (at most 4 KiB), or nil when it cannot be read.
---@param path string
---@param lines integer
---@return string?
function M.tail(path, lines)
  local handle = io.open(path, "rb")
  if not handle then return nil end
  local size = handle:seek("end")
  handle:seek("set", math.max(0, size - MAX_BYTES * 4))
  local text = handle:read("a")
  handle:close()
  local kept = {}
  for line in text:gmatch("[^\r\n]+") do
    kept[#kept + 1] = line
    if #kept > lines then table.remove(kept, 1) end
  end
  local joined = table.concat(kept, "\n")
  if #joined > MAX_BYTES then joined = joined:sub(-MAX_BYTES) end
  return joined
end

--- A report of a failed configure: the tails of the two CMake logs and the names that `CMakeFiles` holds.
---@param build_dir string the build directory (`-B`)
---@param lines? integer lines of each log (default 40)
---@return string
function M.collect(build_dir, lines)
  lines = lines or 40
  local parts = {}
  for _, name in ipairs({ "CMakeError.log", "CMakeOutput.log" }) do
    local text = M.tail(build_dir .. "/CMakeFiles/" .. name, lines)
    if text then parts[#parts + 1] = ("--- %s (last %d lines)\n%s"):format(name, lines, text) end
  end
  if #parts == 0 then return ("--- no CMake log under %s/CMakeFiles\n"):format(build_dir) end
  local names = util.list_dir(build_dir .. "/CMakeFiles")
  table.sort(names)
  parts[#parts + 1] = "--- CMakeFiles holds: " .. table.concat(names, " ")
  return table.concat(parts, "\n") .. "\n"
end

return M
