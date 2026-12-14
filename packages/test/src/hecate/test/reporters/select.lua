-- Reporters chosen by name, as a command line gives them: `console`, `tap`, `junit` or `json` (the events as JSON lines),
-- each with an optional `:<file>`. A reporter without a file writes to the standard output, and at most one may. The
-- files are opened here and closed by the function that `build` returns.
global <const> require, type, ipairs, pairs, io, table, tostring, pcall, error

local core = require("hecate.core")

---@class hecate.test.reporters.select
local M = {}

local NAMES = { "console", "tap", "junit", "json" }

--- Options of `build`.
---@class hecate.test.BuildReporterOptions
---@field write? fun(text: string)  receives what the reporters without a file write (default `io.stdout:write`)
---@field console? hecate.test.ConsoleOptions  options of the console reporter (`write` is set by `build`)
---@field open? fun(path: string): table?, string?  opens a file for writing: an object with `write` and `close`, or nil and the reason (default `io.open(path, "wb")`)

---@param message string
local function refuse(message) error(core.ArgumentError("test.reporter: " .. message), 3) end

--- Splits `name` and `name:file` (only the first colon separates: a Windows path has its own).
local function parse(spec)
  if type(spec) ~= "string" or spec == "" then refuse("a reporter is a name, optionally followed by :<file>") end
  local name, file = spec:match("^([%w_]+):(.*)$")
  if name then
    if file == "" then refuse(("the reporter '%s' needs a file name after the colon"):format(name)) end
    return name, file
  end
  return spec, nil
end

--- Builds the reporter for `specs` (default `{ "console" }`) and returns it with a function that closes the files.
--- Raises `hecate.core.ArgumentError` for an unknown name, two reporters on the standard output, the same file twice or a
--- file that cannot be opened.
---@param specs? string[]
---@param options? hecate.test.BuildReporterOptions
---@return hecate.test.Reporter reporter
---@return fun() close
function M.build(specs, options)
  options = options or {}
  specs = (specs ~= nil and #specs > 0) and specs or { "console" }
  local write = options.write or function(text) io.stdout:write(text) end
  local open = options.open or function(path) return io.open(path, "wb") end
  local classes = {
    console = require("hecate.test.reporters.console"),
    tap = require("hecate.test.reporters.tap"),
    junit = require("hecate.test.reporters.junit"),
    json = require("hecate.test.reporters.json_lines"),
  }

  local reporters, handles, seen, on_output = {}, {}, {}, false
  local function close()
    for _, handle in ipairs(handles) do pcall(handle.close, handle) end
    handles = {}
  end
  local ok, err = pcall(function()
    for _, spec in ipairs(specs) do
      local name, file = parse(spec)
      local class = classes[name]
      if class == nil then
        error(core.ArgumentError(("test.reporter: unknown reporter '%s' (%s)"):format(name, table.concat(NAMES, ", "))), 0)
      end
      local target
      if file then
        if seen[file] then refuse(("the file '%s' is given twice"):format(file)) end
        seen[file] = true
        local handle, reason = open(file)
        if not handle then
          error(core.ArgumentError(("test.reporter: cannot write '%s': %s"):format(file, tostring(reason))), 0)
        end
        handles[#handles + 1] = handle
        target = function(text) handle:write(text) end
      else
        if on_output then refuse("two reporters write to the standard output: give one of them a file (name:file)") end
        on_output = true
        target = write
      end
      local reporter_options = { write = target }
      if name == "console" then
        for key, value in pairs(options.console or {}) do reporter_options[key] = value end
        reporter_options.write = target
      end
      reporters[#reporters + 1] = class(reporter_options)
    end
  end)
  if not ok then
    close()
    error(err, 0)
  end
  if #reporters == 1 then return reporters[1], close end
  return require("hecate.test.reporters.multi")(reporters), close
end

return M
