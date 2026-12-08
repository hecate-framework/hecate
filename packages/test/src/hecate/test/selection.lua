-- Command-line selection: turns the arguments of a test command into runner options and paths.
global <const> require, type, ipairs, error, table

local core = require("hecate.core")

---@class hecate.test.ParsedArguments
---@field options hecate.test.RunnerOptions  `filter`, `cases`, `tags`, `exclude_tags` as given
---@field paths string[]  files or directories to discover tests in (empty: the default directory)
---@field extra table<string, string|string[]>  what the options of the caller read (`parse`'s second argument), by key

--- Parsing of the command-line arguments of a test run.
---@class hecate.test.selection
local M = {}

local function fail(message) error(core.ArgumentError("test: " .. message), 3) end

--- Parses the arguments of a test command.
---
--- Options (the value follows `=` or is the next argument): `--filter` (Lua pattern on the full test
--- name, at most once), `--case` (a case name, repeatable), `--tag` and `--exclude-tag` (repeatable).
--- Any other argument is a path; `--` ends the options.
---
--- `extra` adds options of the caller: `extra["--name"] = { key, kind }`, where `kind` is `"value"` (once), `"list"`
--- (repeatable) or `"flag"` (no value, or `--name=<text>`: a flag never takes the next argument). What they read is returned
--- in `extra` of the result, by `key`, as text (a list as a list of texts).
---
--- Raises `hecate.core.ArgumentError` for an unknown option, a missing or empty value, or a repeated `--filter`.
---@param args string[]
---@param extra? table<string, { key: string, kind: "value"|"list"|"flag" }>
---@return hecate.test.ParsedArguments selection
function M.parse(args, extra)
  local options, paths, extras = {}, {}, {}
  local lists = { ["--case"] = "cases", ["--tag"] = "tags", ["--exclude-tag"] = "exclude_tags" }
  local index, count, only_paths = 1, #args, false
  while index <= count do
    local argument = args[index]
    index = index + 1
    if only_paths or argument:sub(1, 2) ~= "--" then
      paths[#paths + 1] = argument
    elseif argument == "--" then
      only_paths = true
    else
      local name, value = argument:match("^(%-%-[%w%-]+)=(.*)$")
      name = name or argument
      local own = extra and extra[name]
      if name ~= "--filter" and not lists[name] and not own then fail("unknown option " .. name) end
      if not (own and own.kind == "flag") and value == nil then
        value = args[index]
        index = index + 1
      end
      if own and own.kind == "flag" then
        extras[own.key] = value or "true"
      elseif value == nil or value == "" then fail("option " .. name .. " needs a value")
      elseif own then
        if own.kind == "list" then
          extras[own.key] = extras[own.key] or {}
          extras[own.key][#extras[own.key] + 1] = value
        else
          if extras[own.key] ~= nil then fail("option " .. name .. " given twice") end
          extras[own.key] = value
        end
      elseif name == "--filter" then
        if options.filter ~= nil then fail("option --filter given twice") end
        options.filter = value
      else
        local key = lists[name]
        options[key] = options[key] or {}
        options[key][#options[key] + 1] = value
      end
    end
  end
  return { options = options, paths = paths, extra = extras }
end

return M
