-- `hecate migrate [status|rollback|new]`: the database migrations of the project. `status`, apply and `rollback` run the
-- `Migrator` of `hecate.migration` in the interpreter of the project (a child process, OQ-132: the CLI does not depend on
-- `migration` nor on the drivers); `new` writes a file and needs neither the database nor the child.
global <const> require, error, ipairs, pairs, os, string, table, tonumber, tostring, type, math

local core = require("hecate.core")
local project_process = require("hecate.cli.internal.project_process")

--- The commands of the migrations.
---@class hecate.cli.commands.migrate
local M = {}

--- The environment variable that holds the connection URL when `--database` is not given.
M.DATABASE_VARIABLE = "HECATE_DATABASE_URL"

--- The program that the child runs: it reads the migration files of the directory, opens the connection with the driver of
--- the scheme of the URL, runs the action of the `Migrator` and writes the result as JSON. The values come through the
--- environment, never through the text of the program. The module names are built in the program text because
--- `hecate.migration` and the drivers are rocks of the project, not dependencies of the CLI (`check-boundaries` reads the
--- sources).
M.CHILD_PROGRAM = [[
local reactor = require("hecate.reactor")
local json = require("hecate.json")
local migration = require("hecate" .. ".migration")
local drivers = { postgresql = "postgresql", postgres = "postgresql", mysql = "mysql", mariadb = "mysql", sqlite = "sqlite" }
local url = os.getenv("HECATE_CLI_DATABASE")
local scheme = (url:match("^([%a][%w+.-]*)://") or ""):lower()
if not drivers[scheme] then
  io.stderr:write("no driver for the scheme '" .. scheme .. "' (postgresql, mysql, mariadb and sqlite are supported)\n")
  os.exit(3)
end
local directory = os.getenv("HECATE_CLI_DIRECTORY")
local action = os.getenv("HECATE_CLI_ACTION")
local ok, failure = pcall(reactor.run, function()
  local names = {}
  if reactor.fs.stat(directory) then
    for _, entry in ipairs(reactor.fs.list(directory)) do
      if entry.name:match("%.lua$") then names[#names + 1] = entry.name end
    end
  end
  table.sort(names)
  local migrations = {}
  for _, name in ipairs(names) do
    migrations[#migrations + 1] = migration.from_source(name, reactor.fs.read_file(directory .. "/" .. name))
  end
  local connection = require("hecate." .. drivers[scheme]).connect(url)
  local migrator = migration.Migrator({ connection = connection, migrations = migrations })
  local ok, result = pcall(function()
    if action == "status" then return { migrations = migrator:status() } end
    if action == "apply" then return { applied = migrator:apply({ to = os.getenv("HECATE_CLI_TO") }) } end
    return { rolled_back = migrator:rollback({ steps = math.tointeger(tonumber(os.getenv("HECATE_CLI_STEPS"))) }) }
  end)
  pcall(connection.close, connection)
  if not ok then error(result, 0) end
  io.stdout:write(json.encode(result))
end)
if not ok then
  io.stderr:write((type(failure) == "table" and failure.message or tostring(failure)) .. "\n")
  os.exit(1)
end
]]

---@class hecate.cli.MigrateDependencies
---@field run fun(main: async fun(): any): any  runs a suspending computation to completion (the reactor)
---@field run_process async fun(program: string, args: string[], options: { env?: table<string, string>, cwd?: string }): { code: integer, stdout: string, stderr: string }
---@field interpreter string
---@field interpreter_arguments? string[]
---@field getenv fun(name: string): string?
---@field decode fun(text: string): any
---@field now fun(): integer  seconds since the epoch
---@field exists async fun(path: string): boolean
---@field make_directory async fun(path: string)  creates the directory when it does not exist
---@field write async fun(path: string, text: string)

local function project_directory(context)
  return (context.runtime.project_dir or "."):gsub("/+$", "")
end

--- Runs `action` in the child and returns its decoded result. Returns nil and the exit code when it is a usage error.
local function through_child(name, action, context, dependencies, extra)
  local options = context.arguments.options
  if #context.arguments.positionals > 0 then
    context.print_error("hecate " .. name .. ": takes no argument")
    return nil, 2
  end
  local database = (options.database --[[@as string?]]) or dependencies.getenv(M.DATABASE_VARIABLE)
  if database == nil or database == "" then
    context.print_error("hecate " .. name .. ": no database: set " .. M.DATABASE_VARIABLE .. " or pass --database=<url> (for example postgresql://user@localhost/app)")
    return nil, 1
  end
  local environment = {
    HECATE_CLI_ACTION = action,
    HECATE_CLI_DIRECTORY = (options.directory --[[@as string?]]) or "migrations",
    HECATE_CLI_DATABASE = database,
  }
  for key, value in pairs(extra or {}) do environment[key] = value end
  local result = dependencies.run(function()
    return project_process.run(context, dependencies, M.CHILD_PROGRAM, environment, "the migrations")
  end)
  return dependencies.decode(result.stdout)
end

--- `hecate migrate status`: every migration with its state; exit 1 when one was edited after it was applied or is gone.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.status(context, dependencies)
  local result, code = through_child("migrate status", "status", context, dependencies)
  if not result then return code end
  local counts = { applied = 0, pending = 0, changed = 0, missing = 0 }
  local lines = {}
  for _, line in ipairs(result.migrations) do
    counts[line.state] = (counts[line.state] or 0) + 1
    lines[#lines + 1] = string.format("%-8s %-16s %-30s %s", line.state, line.id, line.name, line.applied_at or "")
  end
  lines[#lines + 1] = string.format("%d applied, %d pending, %d changed, %d missing", counts.applied, counts.pending, counts.changed, counts.missing)
  local sound = counts.changed == 0 and counts.missing == 0
  context.emit({ ok = sound, migrations = result.migrations }, table.concat(lines, "\n"))
  return sound and 0 or 1
end

--- `hecate migrate [--to=<id>]`: applies the pending migrations in order.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.apply(context, dependencies)
  local result, code = through_child("migrate", "apply", context, dependencies, { HECATE_CLI_TO = context.arguments.options.to })
  if not result then return code end
  if #result.applied == 0 then
    context.emit({ ok = true, applied = {} }, "Nothing to apply: the database is up to date.")
    return 0
  end
  local lines = {}
  for _, id in ipairs(result.applied) do lines[#lines + 1] = "applied " .. id end
  lines[#lines + 1] = string.format("%d migration(s) applied", #result.applied)
  context.emit({ ok = true, applied = result.applied }, table.concat(lines, "\n"))
  return 0
end

--- `hecate migrate rollback [--steps=<n>]`: undoes the latest applied migrations (one by default), newest first.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.rollback(context, dependencies)
  local steps = (context.arguments.options.steps --[[@as string?]]) or "1"
  if not steps:match("^%d+$") or tonumber(steps) < 1 then
    context.print_error("hecate migrate rollback: --steps is a positive integer, got '" .. steps .. "'")
    return 2
  end
  local result, code = through_child("migrate rollback", "rollback", context, dependencies, { HECATE_CLI_STEPS = steps })
  if not result then return code end
  local lines = {}
  for _, id in ipairs(result.rolled_back) do lines[#lines + 1] = "rolled back " .. id end
  lines[#lines + 1] = string.format("%d migration(s) rolled back", #result.rolled_back)
  context.emit({ ok = true, rolled_back = result.rolled_back }, table.concat(lines, "\n"))
  return 0
end

--- The text of a new migration file.
---@param class_name string
---@return string
function M.template(class_name)
  return string.format([[
local core = require("hecate.core")
local migration = require("hecate%s")

local %s = core.class("%s", migration.Migration)

--- Applies the change. `context:execute` takes an expression tree of `hecate.query` (for example `query.definition`) or text.
function %s:up(context)
end

--- Undoes the change; delete this method when the migration cannot be undone.
function %s:down(context)
end

return core.finalise(%s)
]], ".migration", class_name, class_name, class_name, class_name, class_name)
end

--- `hecate migrate new <name>`: writes `migrations/<UTC timestamp>_<name>.lua`.
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.new(context, dependencies)
  local positionals = context.arguments.positionals
  if #positionals ~= 1 then
    context.print_error("hecate migrate new: name the migration, for example `hecate migrate new create_users`")
    return 2
  end
  local name = positionals[1]
  if not name:match("^[a-z][a-z0-9_]*$") then
    context.print_error("hecate migrate new: '" .. name .. "' is not a name: use lower case letters, digits and underscores, starting with a letter")
    return 2
  end
  local directory = (context.arguments.options.directory --[[@as string?]]) or "migrations"
  local relative = directory .. "/" .. os.date("!%Y%m%d%H%M%S", dependencies.now()) .. "_" .. name .. ".lua"
  local base = directory:match("^/") and "" or (project_directory(context) .. "/")
  local class_name = name:gsub("_?(%l)([%l%d]*)", function(first, rest) return first:upper() .. rest end)
  dependencies.run(function()
    if dependencies.exists(base .. relative) then
      error(core.ConfigurationError({ message = relative .. " already exists" }), 0)
    end
    dependencies.make_directory(base .. directory)
    dependencies.write(base .. relative, M.template(class_name))
  end)
  context.emit({ ok = true, file = relative }, "created " .. relative)
  return 0
end

--- Runs the command `name` (`migrate`, `migrate status`, ...).
---@param name string
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.run(name, context, dependencies)
  if name == "migrate status" then return M.status(context, dependencies) end
  if name == "migrate rollback" then return M.rollback(context, dependencies) end
  if name == "migrate new" then return M.new(context, dependencies) end
  return M.apply(context, dependencies)
end

--- The real dependencies: the reactor, the JSON codec and the file system.
---@param context hecate.cli.Context
---@return hecate.cli.MigrateDependencies
function M.real_dependencies(context)
  local reactor = require("hecate.reactor")
  local json = require("hecate.json")
  return {
    run = function(task) return reactor.run(task) end,
    run_process = function(program, args, options) return reactor.run_process(program, args, options) end,
    interpreter = context.runtime.lua_interpreter or "lua",
    interpreter_arguments = context.runtime.lua_interpreter_arguments,
    getenv = os.getenv,
    decode = function(text) return json.decode(text) end,
    now = os.time,
    exists = function(path) return reactor.fs.stat(path) ~= nil end,
    make_directory = function(path)
      for _, made in ipairs(require("hecate.cli.internal.project_environment").directories_of(path .. "/x")) do
        if not reactor.fs.stat(made) then reactor.fs.mkdir(made) end
      end
    end,
    write = function(path, text) reactor.fs.write_file(path, text) end,
  }
end

local DATABASE = { name = "database", takes_value = true, value = "url", summary = "Connection URL (default: the variable " .. M.DATABASE_VARIABLE .. ")" }
local DIRECTORY = { name = "directory", takes_value = true, value = "path", summary = "The migrations directory of the project (default: migrations)" }

--- The commands, as `hecate.cli.Command` values.
---@type hecate.cli.Command[]
M.commands = {
  {
    name = "migrate",
    summary = "Apply the pending migrations of the project",
    options = { DATABASE, DIRECTORY, { name = "to", takes_value = true, value = "id", summary = "Stop after this migration" } },
    run = function(context) return M.apply(context, M.real_dependencies(context)) end,
  },
  {
    name = "migrate status",
    summary = "List the migrations and whether the database has them; exit 1 when one was edited or is gone",
    options = { DATABASE, DIRECTORY },
    run = function(context) return M.status(context, M.real_dependencies(context)) end,
  },
  {
    name = "migrate rollback",
    summary = "Undo the latest applied migrations",
    options = { DATABASE, DIRECTORY, { name = "steps", takes_value = true, value = "n", summary = "How many migrations to undo (default 1)" } },
    run = function(context) return M.rollback(context, M.real_dependencies(context)) end,
  },
  {
    name = "migrate new",
    summary = "Create an empty migration file",
    usage = "<name>",
    options = { DIRECTORY },
    run = function(context) return M.new(context, M.real_dependencies(context)) end,
  },
}

return M
