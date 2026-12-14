-- `hecate generate compose [dev|prod] [--output <file>] [--force]`: writes the Docker Compose example of the documentation
-- (`docker/compose/`, the guide "Run with Docker Compose") into `docker-compose.yml`, with the Hecate version filled in
-- and nothing more: no file tailored to the project. `dev` (the default) runs the application in the build image with the
-- project mounted and a Swagger UI viewer; `prod` runs an application image that you build `FROM hecateframework/runtime`. An existing
-- file is kept unless `--force`, which prints the unified diff of the existing and the new file, then overwrites (nothing is
-- rewritten when they are equal).
global <const> require, tostring

local compose = require("hecate.cli.templates.compose")
local line_diff = require("hecate.cli.internal.line_diff")

local DEFAULT_OUTPUT = "docker-compose.yml"

---@class hecate.cli.GenerateComposeDependencies
---@field fs { read: fun(path: string): string? }  (`fun`, not `async fun`: it runs a reactor of its own, so it is called outside `run`)
---@field write async fun(path: string, text: string)
---@field exists async fun(path: string): boolean
---@field run fun(main: async fun(): any): any

--- The `generate compose` command.
---@class hecate.cli.commands.generate_compose: hecate.cli.Command
---@field execute fun(context: hecate.cli.Context, dependencies: hecate.cli.GenerateComposeDependencies): integer
local command = {
  name = "generate compose",
  summary = "Generate the Docker Compose example of the documentation (dev, prod)",
  usage = "[dev|prod] [--output <file>] [--force]",
  options = {
    { name = "output", takes_value = true, value = "file", summary = "Write the file here (default: docker-compose.yml)" },
    { name = "force", summary = "Overwrite the output file when it exists" },
  },
}

--- Runs the command.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.GenerateComposeDependencies
---@return integer exit_code
function command.execute(context, dependencies)
  local options = context.arguments.options
  local positionals = context.arguments.positionals
  if #positionals > 1 then
    context.print_error("hecate generate compose: takes at most one kind (dev or prod)")
    return 2
  end
  local kind = positionals[1] or "dev"
  if not compose.kinds[kind] then
    context.print_error("hecate generate compose: unknown kind '" .. tostring(kind):gsub("%c", "?") .. "' (available: dev, prod)")
    return 2
  end
  local text = compose.text(kind, context.runtime.hecate_version)
  local output = (options.output --[[@as string?]]) or DEFAULT_OUTPUT
  local previous = options.force and dependencies.fs.read(output) or nil -- starts a reactor: outside `run`
  local diff, unchanged
  local code = dependencies.run(function()
    if dependencies.exists(output) then
      if not options.force then
        context.print_error("hecate generate compose: " .. output .. " already exists; pass --force to overwrite it")
        return 1
      end
      diff = line_diff.unified(previous or "", text, output, output .. " (new)")
      unchanged = diff == nil
      if unchanged then return 0 end
    end
    dependencies.write(output, text)
    return 0
  end)
  if code ~= 0 then return code end
  if unchanged then
    context.emit({ output = output, unchanged = true }, output .. " is unchanged.")
    return 0
  end
  context.emit({ output = output, kind = kind, diff = diff }, (diff and (diff .. "\n") or "") .. "Wrote " .. output .. ".")
  return 0
end

--- Runs `hecate generate compose` with the real file system and reactor.
---@param context hecate.cli.Context
---@return integer exit_code
function command.run(context)
  local project_environment = require("hecate.cli.internal.project_environment")
  local reactor = require("hecate.reactor")
  local environment = project_environment.real(context.runtime)
  return command.execute(context, {
    fs = { read = function(path) return reactor.run(function()
      if not reactor.fs.stat(path) then return nil end
      return reactor.fs.read_file(path)
    end) end },
    write = environment.fs.write,
    exists = function(path) return reactor.fs.stat(path) ~= nil end, -- called inside `run`, which is the reactor
    run = environment.run,
  })
end

return command
