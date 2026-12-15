-- `hecate doc build [--audience=<name>] [--output=<dir>] [--yes]`: builds the documentation site of the project with
-- `hecate.doc.generate_project_documentation`, from the `doc` section of `hecate.project.lua`; the flags override the section.
-- When the project asks for a code reference (`package_name`), LuaLS runs the plugins that its configuration files declare:
-- the command says so and asks before going on (`--yes` answers for CI; nothing answering means no).
global <const> require, error, io, ipairs, pairs, string, table, type

local core = require("hecate.core")
local manifest_module = require("hecate.cli.manifest")
local project_process = require("hecate.cli.internal.project_process")
local templates = require("hecate.cli.templates")

local MANIFEST = "hecate.project.lua"

---@class hecate.cli.DocDependencies
---@field fs { read: fun(path: string): string? }  reads a file, nil when it does not exist  (`fun`, not `async fun`: it runs a reactor of its own, so it is called outside `run`)
---@field run fun(main: async fun(): any): any  runs a suspending computation to completion (the reactor)
---@field ask fun(question: string): boolean  asks a yes/no question; false when nothing answers
---@field generate async fun(options: table, module: string): { files: integer, bytes: integer, problems: string[], sites: { audience: string, files: integer, bytes: integer, directory: string }[] }  builds the site (inside the reactor); the real one runs `hecate.doc` in the interpreter of the project

local WARNING = "hecate doc build: the code reference runs LuaLS, which runs the plugin declared by any LuaLS configuration "
  .. "reachable from the documented directory (.luarc.json, .luarc.jsonc, .vscode/settings.json), with full file and command "
  .. "access as the current user. Build only a project you trust."

--- The `doc build` command.
---@class hecate.cli.commands.doc: hecate.cli.Command
---@field execute fun(context: hecate.cli.Context, dependencies: hecate.cli.DocDependencies): integer
local command = {
  name = "doc build",
  summary = "Build the documentation site of the project",
  options = {
    { name = "audience", takes_value = true, value = "name", repeatable = true, summary = "Build this audience tree (`user` or `maintainer`, repeatable; default `maintainer`)" },
    { name = "output", takes_value = true, value = "dir", summary = "Write the sites to this directory (default `docs/dist`)" },
    { name = "yes", summary = "Run the code reference without asking (for CI)" },
  },
}

--- Runs the command with the given file system, reactor, prompt and generator.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.DocDependencies
---@return integer exit_code
function command.execute(context, dependencies)
  local text = dependencies.fs.read(MANIFEST)
  if text == nil then
    error(core.ConfigurationError({ message = MANIFEST .. " not found in the current directory: run `hecate new <name>` to create a project" }), 0)
  end
  local manifest = manifest_module.parse(text)
  local options = {}
  for key, value in pairs(manifest.doc or {}) do options[key] = value end
  local given = context.arguments.options
  for _, audience in ipairs((given.audience or {}) --[[@as string[] ]]) do
    if audience ~= "user" and audience ~= "maintainer" then
      context.print_error("hecate doc build: --audience takes `user` or `maintainer`, got '" .. audience .. "'")
      return 2
    end
  end
  if given.output then options.output_dir = given.output end
  if given.audience then options.audiences = given.audience end
  options.project_dir = context.runtime.project_dir

  if options.package_name and not given.yes then
    context.print_error(WARNING)
    if not dependencies.ask("Run LuaLS on this project? [y/N] ") then
      context.print_error("hecate doc build: stopped; pass --yes to run without asking, or remove `package_name` from the `doc` section")
      return 1
    end
  end

  local report = dependencies.run(function() return dependencies.generate(options, templates.module_name(manifest.name)) end)
  local lines = {}
  for _, site in ipairs(report.sites) do
    lines[#lines + 1] = string.format("%-11s %d files, %d bytes -> %s", site.audience, site.files, site.bytes, site.directory)
  end
  for _, problem in ipairs(report.problems) do lines[#lines + 1] = "problem: " .. problem end
  context.emit({ ok = #report.problems == 0, files = report.files, bytes = report.bytes, problems = report.problems, sites = report.sites }, table.concat(lines, "\n"))
  return #report.problems > 0 and 1 or 0
end

--- The program that builds the site in the interpreter of the project (`hecate.doc` is a rock of the project, so its name is built
--- in the text: `check-boundaries` reads the sources): the options come as JSON in the environment (small:
--- paths and names), the report goes out as JSON. It runs in a reactor of its own, as `hecate.doc` suspends.
command.PROGRAM = [[
local json = require("hecate.json")
local reactor = require("hecate.reactor")
local doc = require("hecate" .. ".doc")
local options = json.decode(os.getenv("HECATE_CLI_OPTIONS"))
-- The configuration reference comes from the application of the project (`Application:configuration_schema()`, the single
-- source): the module of the project builds it with the configuration the framework gives it. Without such a module the
-- reference is left out.
local module = os.getenv("HECATE_CLI_MODULE")
if module then
  local loaded, project = pcall(require, module)
  if loaded and type(project) == "table" and type(project.application) == "function" then
    local built, application = pcall(function()
      local application_options = {}
      local has_config, config = pcall(require, "hecate" .. ".config")
      if has_config then application_options.configuration = config.load({ properties = {} }) end
      return project.application(application_options)
    end)
    if built then options.application = application
    else io.stderr:write("the configuration reference is left out: the application of '" .. module .. "' cannot be built: " .. tostring(application) .. "\n") end
  end
end
local report = reactor.run(function() return doc.generate_project_documentation(options) end)
io.write(json.encode(report))
]]

--- Runs `hecate doc build` with the real file system and reactor, the standard input for the question, and `hecate.doc` of
--- the project (in its interpreter: the executable does not carry it).
---@param context hecate.cli.Context
---@return integer exit_code
function command.run(context)
  local reactor = require("hecate.reactor")
  local json = require("hecate.json")
  local process = {
    run_process = function(program, args, options) return reactor.run_process(program, args, options) end,
    interpreter = context.runtime.lua_interpreter or "lua",
    interpreter_arguments = context.runtime.lua_interpreter_arguments,
  }
  return command.execute(context, {
    fs = { read = function(path) return reactor.run(function()
      if not reactor.fs.stat(path) then return nil end
      return reactor.fs.read_file(path)
    end) end },
    run = function(task) return reactor.run(task) end,
    ask = function(question)
      io.stderr:write(question)
      local answer = io.read("l")
      if answer == nil then io.stderr:write("\n") end -- the end of the input: the next message starts on its own line
      return type(answer) == "string" and answer:lower():match("^%s*y") ~= nil
    end,
    generate = function(options, module)
      local result = project_process.run(context, process, command.PROGRAM, { HECATE_CLI_OPTIONS = json.encode(options), HECATE_CLI_MODULE = module }, "the build of the documentation")
      return json.decode(result.stdout)
    end,
  })
end

return command
