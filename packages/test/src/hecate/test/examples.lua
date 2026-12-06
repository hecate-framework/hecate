-- Runner for the examples tests of every package (ported from the bootstrap harness) (owner request, 2026-11-12;
-- `docs/architecture/documentation.md`, "Code examples"). An example is a tested file: it runs without error, and
-- what a line prints is written in a `-- Prints:` block directly under that line (the comment lines that follow
-- it, each starting with `-- `, continue the expected output). Output is never gathered at the end of the example.
--
-- Matching: each `print` is attributed to the innermost line of the example that is running when it is called. A
-- block expects the output of exactly one line, the last line printing before the block, and that line is followed
-- by the block with only the rest of its statement in between: the remaining arguments of a call spanning several
-- lines, or closing lines such as `end)`. Examples write through `print` only: `io.write` and `io.stdout` are refused.
global <const> require, ipairs, table, io, string, tostring, assert, load, xpcall, debug, pairs, _G, error, _VERSION

---@class hecate.test.examples
local M = {}

--- Line numbers (1-based) of a Lua source that hold comment text, found by a tolerant lexer: strings, long
--- strings and long comments are honoured, so `--` inside a string is not a comment. Never fails on invalid code.
---@param source string
---@return table<integer, true> lines
---@return table<integer, string> comments  comment text per line (concatenated when a line holds several)
---@return table<integer, true> inner  lines inside a long comment or long string, after its first line
local function comment_lines(source)
  local lines, comments, inner = {}, {}, {}
  local function within(from, spanned)
    for number = from + 1, from + spanned do inner[number] = true end
  end
  local function mark(from, to, text)
    local first = 1
    for number = from, to do
      lines[number] = true
      local stop = text:find("\n", first, true)
      local piece = text:sub(first, (stop or #text + 1) - 1)
      comments[number] = (comments[number] or "") .. piece
      first = (stop or #text) + 1
    end
  end
  local position, line, length = 1, 1, #source
  local function count(from, to)
    local _, newlines = source:sub(from, to):gsub("\n", "")
    return newlines
  end
  while position <= length do
    local c = source:sub(position, position)
    if c == "\n" then
      line = line + 1
      position = position + 1
    elseif c == "-" and source:sub(position + 1, position + 1) == "-" then
      local level = source:match("^%[(=*)%[", position + 2)
      if level then
        local close = "]" .. level .. "]"
        local stop = source:find(close, position + 4 + #level, true)
        local last = stop and stop + #close - 1 or length
        local text = source:sub(position, last)
        local spanned = count(position, last)
        mark(line, line + spanned, text)
        within(line, spanned)
        line = line + spanned
        position = last + 1
      else
        local stop = source:find("\n", position, true) or length + 1
        mark(line, line, (source:sub(position, stop - 1):gsub("\r$", "")))
        position = stop
      end
    elseif c == "[" and source:match("^%[=*%[", position) then
      local level = source:match("^%[(=*)%[", position)
      local close = "]" .. level .. "]"
      local stop = source:find(close, position + 2 + #level, true)
      local last = stop and stop + #close - 1 or length
      local spanned = count(position, last)
      within(line, spanned)
      line = line + spanned
      position = last + 1
    elseif c == '"' or c == "'" then
      local cursor = position + 1
      while cursor <= length do
        local d = source:sub(cursor, cursor)
        if d == "\\" then
          local escaped = source:sub(cursor + 1, cursor + 2)
          if escaped == "\r\n" or escaped == "\n\r" then
            line = line + 1 -- an escaped line break of two characters
            cursor = cursor + 3
          elseif escaped:sub(1, 1) == "\n" or escaped:sub(1, 1) == "\r" then
            line = line + 1
            cursor = cursor + 2
          elseif escaped:sub(1, 1) == "z" then
            -- `\z` skips the following white space, line breaks included
            local blank = source:match("^%s*", cursor + 2)
            line = line + count(cursor + 2, cursor + 1 + #blank)
            cursor = cursor + 2 + #blank
          else
            cursor = cursor + 2
          end
        elseif d == c then
          break
        elseif d == "\n" then
          break -- unfinished string: stop at the end of the line, as Lua would report it
        else
          cursor = cursor + 1
        end
      end
      position = cursor + 1
      if source:sub(cursor, cursor) == "\n" then
        position = cursor
      end
    else
      position = position + 1
    end
  end
  return lines, comments, inner
end



--- The `-- Prints:` blocks of a source.
---@param source string
---@return { line: integer, last: integer, text: string }[] blocks  `line` is the line of `-- Prints:`, `last` its last
function M.expectations(source)
  local blocks, current = {}, nil
  local number = 0
  local _, _, inner = comment_lines(source)
  for line in (source .. "\n"):gmatch("(.-)\r?\n") do
    number = number + 1
    local first = not inner[number]
      and (line:match("^%s*%-%- Prints: ?(.*)$") or (line:match("^%s*%-%- Prints:$") and ""))
    if first then
      current = { line = number, last = number, lines = { first } }
      blocks[#blocks + 1] = current
    elseif current then
      local more = line:match("^%s*%-%- ?(.*)$")
      if more == nil or line:match("^%s*%-%-%[") then
        current = nil
      else
        current.lines[#current.lines + 1] = more
        current.last = number
      end
    end
  end
  local result = {}
  for index, block in ipairs(blocks) do
    result[index] = { line = block.line, last = block.last, text = table.concat(block.lines, "\n") }
  end
  return result
end

--- Splits a source into lines.
---@param source string
---@return string[]
local function split(source)
  local lines = {}
  for line in (source .. "\n"):gmatch("(.-)\r?\n") do lines[#lines + 1] = line end
  return lines
end

--- True when a line holds nothing but the end of a statement: `end`, closing brackets, separators or an `until`.
---@param text string
---@return boolean
local function closes(text)
  if text:match("^%s*until%f[%W]") then return true end
  local rest = text:gsub("%f[%w_]end%f[^%w_]", ""):gsub("[%s%)%]},;]", "")
  return rest == ""
end

--- Bracket depth change of a line, strings and comments left out (an approximation good enough for examples).
---@param text string
---@return integer
local function depth(text)
  local code = text:gsub("\\.", ""):gsub('"[^"]*"', ""):gsub("'[^']*'", ""):gsub("%-%-.*$", "")
  local _, opened = code:gsub("[%(%[{]", "")
  local _, closed = code:gsub("[%)%]}]", "")
  return opened - closed
end

--- Checks captured output against the blocks of a source.
---@param source string
---@param outputs { line: integer, text: string }[]  in the order they were printed
---@return string? problem  nil when the output is exactly what the blocks say, where they say it
function M.compare(source, outputs)
  local blocks, lines = M.expectations(source), split(source)
  if #blocks == 0 and #outputs == 0 then return "the example has no `-- Prints:` block" end
  local received = {}
  for _, output in ipairs(outputs) do
    if output.line == 0 then
      return ("%q is not attributable to a line of the example (none was running): print inline")
        :format(output.text)
    end
    local owner
    for index, block in ipairs(blocks) do
      if block.line > output.line then
        owner = index
        break
      end
    end
    if owner == nil then
      return ("line %d prints %q but no `-- Prints:` block follows it"):format(output.line, output.text)
    end
    local entry = received[owner]
    if entry == nil then
      entry = { from = output.line, texts = {} }
      received[owner] = entry
    elseif entry.from ~= output.line then
      return ("lines %d and %d print into the same `-- Prints:` block (line %d): give each its own block, directly "
        .. "under it"):format(entry.from, output.line, blocks[owner].line)
    end
    entry.texts[#entry.texts + 1] = output.text
  end
  for index, block in ipairs(blocks) do
    local entry = received[index]
    if entry == nil then
      return ("the `-- Prints:` block of line %d expects %q, but nothing printed it"):format(block.line, block.text)
    end
    local open = depth(lines[entry.from])
    for between = entry.from + 1, block.line - 1 do
      local text = lines[between]
      local continued = open > 0 and not text:match("^%s*$") and not text:match("^%s*%-%-")
      open = open + depth(text)
      if not (continued or closes(text)) then
        return ("the `-- Prints:` block of line %d is not directly under line %d, which prints it"):format(
          block.line, entry.from)
      end
    end
    local actual = table.concat(entry.texts, "\n")
    if actual ~= block.text then
      return ("the `-- Prints:` block of line %d expects %q, line %d printed %q"):format(
        block.line, block.text, entry.from, actual)
    end
  end
  return nil
end

--- Runs an example file and checks its output.
---@param path string
---@param globals table?  extra globals of the example's environment (for example a patched `require`)
---@return string? problem  nil when it ran and printed what its blocks say
function M.run(path, globals)
  local file = assert(io.open(path, "rb"))
  local source = file:read("a")
  file:close()
  local chunkname = "@" .. path
  local outputs = {}
  local environment = {}
  for key, value in pairs(globals or {}) do environment[key] = value end
  environment.print = function(...)
    local parts = table.pack(...)
    for i = 1, parts.n do parts[i] = tostring(parts[i]) end
    local line = 0
    for level = 2, 200 do
      local info = debug.getinfo(level, "Sl")
      if info == nil then break end
      if info.source == chunkname then
        line = info.currentline
        break
      end
    end
    for text in (table.concat(parts, "\t") .. "\n"):gmatch("(.-)\n") do
      outputs[#outputs + 1] = { line = line, text = text }
    end
  end
  environment._G = environment
  local function refused() error("an example writes through `print` only, never `io.write` or `io.stdout`", 2) end
  -- a copy of the globals, not a metatable (the object model owns metatables): the example sees the same functions
  local sandboxed_io = {}
  for key, value in pairs(io) do sandboxed_io[key] = value end
  sandboxed_io.write = refused
  sandboxed_io.stdout = { write = refused, flush = refused, setvbuf = refused, close = refused }
  environment.io = sandboxed_io
  for key, value in pairs(_G) do
    if environment[key] == nil then environment[key] = value end
  end
  local chunk, message = load(source, chunkname, "t", environment)
  if not chunk then return message end
  local ok, failure = xpcall(chunk, debug.traceback)
  if not ok then return tostring(failure) end
  local problem = M.compare(source, outputs)
  return problem and (path .. ": " .. problem) or nil
end

--- Runs the named examples of a package directory and fails the case with every problem found.
---@param case table  the running test case (`self`)
---@param directory string  the package's `examples` directory
---@param names string[]  example names, without `.lua`
---@param globals table?  extra globals for every example
function M.check(case, directory, names, globals)
  local problems = {}
  for _, name in ipairs(names) do
    problems[#problems + 1] = M.run(("%s/%s.lua"):format(directory, name), globals)
  end
  if #problems > 0 then case:fail(table.concat(problems, "\n")) end
end

return M
