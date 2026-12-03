-- Reads a stream of bytes line by line, holding one line in memory at a
-- time, however the chunks cut the text.
local hecate = require("hecate")

local lines = {}

--- Iterates over the lines of a stream: the line number and the line without
--- its line ending. A line longer than `max_line` bytes is refused with a 413
--- problem, so that a client cannot make the application buffer a whole file
--- by never sending a newline.
---@async
---@param stream hecate.http.ContentStream|{ read: fun(self: any): string? }
---@param max_line integer
---@return fun(): integer?, string?
function lines.each(stream, max_line)
  local pending, number, finished = "", 0, false
  local function refuse()
    error(hecate.problem.ContentTooLarge({
      detail = ("A line is longer than %d bytes."):format(max_line),
      extensions = { line = number + 1 },
    }))
  end
  return function()
    while true do
      local newline = pending:find("\n", 1, true)
      if newline then
        if newline - 1 > max_line then refuse() end
        local line = pending:sub(1, newline - 1)
        pending = pending:sub(newline + 1)
        number = number + 1
        return number, (line:gsub("\r$", ""))
      end
      if #pending > max_line then refuse() end
      if finished then
        if pending == "" then return nil end
        local line = pending
        pending, number = "", number + 1
        return number, line
      end
      local chunk = stream:read()
      if chunk == nil then finished = true else pending = pending .. chunk end
    end
  end
end

return lines
