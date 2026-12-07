-- Which runner a test file is written for, while the repository migrates from the bootstrap harness to `hecate.test`
-- (removed with the harness).
local M = {}

--- True when the text of a test file names `harness.test` (a `require`, or a `pcall(require, ...)` fallback): the file
--- is written for the bootstrap harness. The others run under `hecate.test`.
---@param text string
---@return boolean
function M.uses_harness(text)
  return text:find("harness.test", 1, true) ~= nil
end

return M
