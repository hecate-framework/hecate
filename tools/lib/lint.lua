-- Lint rules for library sources (coding-standards.md, "Language level").
-- 1. The chunk compiles (luac -p).
-- 2. It declares its globals with a `global` statement, which makes every other free
--    name a compile-time error in Lua 5.5 (no implicit globals, no global writes).
-- 3. A public function does not return `nil, <message>` (ADR 0018): a failure raises a `hecate.core.Error`, an expected
--    absence returns plain `nil`. Exempt: local functions, functions whose name starts with `_` (the private reading that
--    the public function and its `try_` form wrap), anonymous functions, files under `internal/`, and a line (or the
--    function header above it) that carries `-- lint: allow-nil-message` with its reason.
local M = {}

local MESSAGE_NAMES = { reason = true, message = true, err = true, problem = true, detail = true, error = true }
local MARKER = "lint: allow-nil-message"

local function indent_of(line) return #line:match("^[ \t]*") end

--- The header line (and its index) of the function that encloses line `index`, or nil at chunk level.
local function enclosing_header(lines, index)
  local limit = indent_of(lines[index])
  for i = index - 1, 1, -1 do
    local line = lines[i]
    if line:find("%S") then
      local indent = indent_of(line)
      if indent < limit then
        if line:find("function[ (]") then return line, i end
        limit = indent
      end
    end
  end
  return nil
end

--- Whether a header declares a public named function (the rule applies to those only).
local function is_public_header(header)
  if header:find("^%s*local%s+function") or header:find("^%s*local%s+[%w_]+%s*=%s*function") then return false end
  local name = header:match("function%s+([%w_%.:]+)%s*%(") or header:match("([%w_]+)%s*=%s*function%s*%(")
  if not name then return false end
  return name:match("([%w_]+)$"):sub(1, 1) ~= "_"
end

--- The `return nil, <message>` lines of public functions, as problem strings.
---@param text string
---@param label string
---@return string[]
function M.check_nil_message(text, label)
  if label:find("/internal/", 1, true) then return {} end
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local problems = {}
  for index, line in ipairs(lines) do
    local value = line:match("^%s*return%s+nil%s*,%s*(.-)%s*$")
      or line:match("%f[%w_]then%s+return%s+nil%s*,%s*(.-)%s+end%s*$")
      or line:match("%f[%w_]else%s+return%s+nil%s*,%s*(.-)%s+end%s*$")
    if value and not line:find(MARKER, 1, true) then
      local literal = value:find("^[\"'%[]") ~= nil
      local named = MESSAGE_NAMES[value:match("^([%w_]+)")] ~= nil and not value:find("^[%w_]+[%.:]")
      if literal or named then
        local header, at = enclosing_header(lines, index)
        if header and is_public_header(header) and not header:find(MARKER, 1, true)
          and not (lines[at - 1] or ""):find(MARKER, 1, true) then
          problems[#problems + 1] = ("%s:%d: a public function returns `nil, <message>` (ADR 0018): raise a hecate.core.Error, or return plain nil for an expected absence; a private `_name` reading may keep the pair"):format(label, index)
        end
      end
    end
  end
  return problems
end

--- Lints a chunk given as text; returns a list of problem strings.
---@param text string
---@param label string
---@return string[]
function M.check_source(text, label)
  local _, err = load(text, "=" .. label, "t")
  if err then return { err } end
  if not text:find("^global[ <]") and not text:find("\nglobal[ <]") then
    return { label .. ": no `global` declaration (library chunks declare the globals they read)" }
  end
  return M.check_nil_message(text, label)
end

--- Lints one file; returns a list of problem strings.
---@param path string
---@param label string
---@return string[]
function M.check_file(path, label)
  local f = io.open(path, "rb")
  if not f then return { label .. ": cannot be read" } end
  local text = f:read("a")
  f:close()
  return M.check_source(text, label)
end

return M
