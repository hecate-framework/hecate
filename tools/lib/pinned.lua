-- Helpers of the `test-pinned` task: the repository's tests also run under a pinned earlier build of `hecate.test`.
local M = {}

--- The commit recorded in the pin file: the first line that is neither blank nor a comment (`#`), up to a space.
---@param text string
---@return string? sha  nil when the file holds no valid commit
---@return string? reason
function M.parse(text)
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local value = line:match("^%s*([^#%s][^%s]*)")
    if value then
      if not value:match("^%x+$") or #value ~= 40 then
        return nil, ("the pin must be a full commit hash of 40 hexadecimal characters, got '%s'"):format(value)
      end
      return value:lower()
    end
  end
  return nil, "the pin file records no commit"
end

--- The packages the pinned run tests: the arguments that are packages, or every package when there is none; `test` is left
--- out, because its tests are about the current sources of `hecate.test` and not about the pinned build.
---@param arguments string[]
---@param all string[]  the packages of the repository
---@return string[]
function M.packages(arguments, all)
  local known = {}
  for _, name in ipairs(all) do known[name] = true end
  local source = #arguments > 0 and arguments or all
  local selected, seen = {}, {}
  for _, name in ipairs(source) do
    if known[name] and name ~= "test" and not seen[name] then
      seen[name] = true
      selected[#selected + 1] = name
    end
  end
  return selected
end

return M
