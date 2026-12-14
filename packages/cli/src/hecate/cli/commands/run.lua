-- `hecate run <script> [-- <arguments>...]`: runs a Lua script of the project in the project environment: a script
-- declared in `scripts` of `hecate.project.lua` (by name), or a `.lua` file of the project (by path). It runs in a child
-- process of the interpreter that runs `hecate`, in the project directory, with the module path of `hecate serve`; the
-- exit code of the script is the one of `hecate run`.
global <const> require, error, pairs, package, table, pcall, tostring

local core = require("hecate.core")
local manifest_module = require("hecate.cli.manifest")
local serve = require("hecate.cli.serve")
local serve_command = require("hecate.cli.commands.serve")
local interpreter = require("hecate.cli.internal.interpreter")

local MANIFEST = "hecate.project.lua"

---@class hecate.cli.RunDependencies
---@field read async fun(path: string): string?  the text of a file, nil when it does not exist (called inside `run`)
---@field exists async fun(path: string): boolean
---@field realpath? async fun(path: string): string?  the canonical path (symbolic links followed), nil when the path does not exist; without it the check stays textual
---@field run fun(main: async fun(): any): any  runs a suspending computation to completion (the reactor)
---@field reactor table  the reactor: `scope`, `select`, `sleep`, `deadline`, `spawn`, `watch_signals`
---@field interpreter string
---@field interpreter_arguments? string[]
---@field windows boolean

--- The `run` command.
---@class hecate.cli.commands.run: hecate.cli.Command
---@field execute fun(context: hecate.cli.Context, dependencies: hecate.cli.RunDependencies): integer
local command = {
  name = "run",
  summary = "Run a script of the project: a name from `scripts` of the manifest, or a .lua file",
  usage = "<script> [-- <arguments>...]",
  options = {
    { name = "env", takes_value = true, value = "name", summary = "Configuration environment, for example development (sets HECATE_ENV; default: HECATE_ENV as it is, else production)" },
  },
}

--- Whether a path stays inside the project: relative, no `..` segment, not a drive or a root.
---@param path string
---@return boolean
function command.inside_project(path)
  if path == "" or path:sub(1, 1) == "/" or path:sub(1, 1) == "\\" or path:match("^%a:") then return false end
  for segment in path:gmatch("[^/\\]+") do
    if segment == ".." then return false end
  end
  return true
end

--- Whether a relative path, once the symbolic links on its way are followed, still ends inside the project: the real path
--- of the file against the real path of the project directory (which may itself be reached through a link). The text
--- check `inside_project` comes first; this one catches a link inside the project that points outside it. A path that
--- does not exist has nothing to follow (`realpath` returns nil): the caller reports it as missing.
---@param project string  the project directory
---@param path string  relative to the project
---@param realpath fun(path: string): string?  the canonical path, nil when it does not exist
---@return boolean inside
function command.resolves_inside_project(project, path, realpath)
  local root, target = realpath(project), realpath(project .. "/" .. path)
  if root == nil or target == nil then return true end
  root, target = root:gsub("\\", "/"):gsub("/+$", ""), target:gsub("\\", "/")
  return target == root or target:sub(1, #root + 1) == root .. "/"
end

--- The file that `target` stands for: the script of that name in the manifest, else `target` itself when it is a `.lua`
--- path. Returns nil and a message when it is neither.
---@param manifest hecate.cli.Manifest
---@param target string
---@param platform? string  `<os>-<architecture>`; the `.lua` extension ignores case on `windows` and `darwin`
---@return string? path
---@return string? message
function command._resolve(manifest, target, platform)
  local declared = (manifest.scripts or {})[target]
  if declared then return declared end
  local ignore_case = platform ~= nil and (platform:match("^windows") ~= nil or platform:match("^darwin") ~= nil)
  if target:match("%.lua$") or (ignore_case and target:lower():match("%.lua$")) then return target end
  local names = {}
  for name in pairs(manifest.scripts or {}) do names[#names + 1] = name end
  table.sort(names)
  return nil, "'" .. target .. "' is not a script of hecate.project.lua"
    .. (#names > 0 and (" (scripts: " .. table.concat(names, ", ") .. ")") or " (it declares no `scripts`)")
    .. ", and not the path of a .lua file"
end

--- Runs the command with the given file system and reactor.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.RunDependencies
---@return integer exit_code
function command.execute(context, dependencies)
  local positionals = context.arguments.positionals
  if #positionals == 0 then
    context.print_error("hecate run: name a script of hecate.project.lua or a .lua file, for example `hecate run seed`; arguments for it follow `--`: `hecate run seed -- --count 5`")
    return 2
  end
  local environment_name = context.arguments.options.env
  if environment_name ~= nil and not serve_command.valid_environment(environment_name) then
    context.print_error("hecate run: --env takes the name of an environment such as development or staging (letters, digits, '_' and '-'; got '" .. tostring(environment_name) .. "')")
    return 2
  end
  local project = (context.runtime.project_dir or "."):gsub("/+$", "")
  local lua = context.runtime.lua_version:match("^%d+%.%d+") or context.runtime.lua_version
  local reactor = dependencies.reactor

  return dependencies.run(function()
    local text = dependencies.read(project .. "/" .. MANIFEST)
    if text == nil then
      error(core.ConfigurationError({ message = MANIFEST .. " not found in the current directory: run `hecate new <name>` to create a project" }), 0)
    end
    local manifest = manifest_module.parse(text)
    local script, message = command._resolve(manifest, positionals[1], context.runtime.platform)
    if not script then error(core.ConfigurationError({ message = message }), 0) end
    if not command.inside_project(script) then
      error(core.ConfigurationError({ message = "'" .. script .. "' leaves the project: a script is a relative path inside the project directory" }), 0)
    end
    if dependencies.realpath and not command.resolves_inside_project(project, script, dependencies.realpath) then
      error(core.ConfigurationError({ message = "'" .. script .. "' leaves the project through a symbolic link: a script is a file inside the project directory" }), 0)
    end
    if not dependencies.exists(project .. "/" .. script) then
      error(core.ConfigurationError({ message = script .. " not found in the project" }), 0)
    end

    -- A script whose name starts with `-` would be read as an option of the interpreter.
    local arguments = { script:sub(1, 1) == "-" and ("./" .. script) or script }
    for index = 2, #positionals do arguments[#arguments + 1] = positionals[index] end
    local names = { "sigint", "sigterm" }
    local signals = reactor.watch_signals(table.unpack(names))
    local env = serve_command.environment(project, lua, nil, environment_name --[[@as string?]])
    local ok, result = pcall(serve.supervise, reactor, {
      start = function()
        return reactor.spawn(dependencies.interpreter, interpreter.arguments(dependencies.interpreter_arguments, arguments), { env = env, cwd = project, own_group = true }) -- glossary-ok: an operating-system process
      end,
      signals = signals,
      shared_console = dependencies.windows,
    })
    signals:close()
    if not ok then error(result, 0) end
    return result
  end)
end

--- Runs `hecate run` with the real reactor, the interpreter that runs this process and the current directory.
---@param context hecate.cli.Context
---@return integer exit_code
function command.run(context)
  local reactor = require("hecate.reactor")
  return command.execute(context, {
    read = function(path)
      if not reactor.fs.stat(path) then return nil end
      return reactor.fs.read_file(path)
    end,
    exists = function(path) return reactor.fs.stat(path) ~= nil end,
    realpath = function(path)
      local found, value = pcall(reactor.fs.realpath, path)
      if found then return value end
      -- Only a path that is not there has nothing to follow; any other failure (no permission, a loop of links) stops the run.
      local errno = core.is_instance_of(value, reactor.IoError) and (value --[[@as hecate.core.Error]]).context.errno or nil
      if errno == "ENOENT" or errno == "ENOTDIR" then return nil end
      error(value, 0)
    end,
    run = function(task) return reactor.run(task) end,
    reactor = reactor,
    interpreter = context.runtime.lua_interpreter or "lua",
    interpreter_arguments = context.runtime.lua_interpreter_arguments,
    windows = package.config:sub(1, 1) == "\\",
  })
end

return command
