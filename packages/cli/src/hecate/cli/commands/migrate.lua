-- `hecate migrate [status|rollback|new]`: the database migrations of the project. `status`, apply and `rollback` run the
-- `Migrator` of `hecate.migration` in the interpreter of the project (a child process, OQ-132: the CLI does not depend on
-- `migration` nor on the drivers); `new` writes a file and needs neither the database nor the child.
global <const> require, error, ipairs, pairs, os, string, table, tonumber, tostring, type, math, pcall, load

local core = require("hecate.core")
local project_process = require("hecate.cli.internal.project_process")
local manifest_module = require("hecate.cli.manifest")
local sandbox = require("hecate.core.sandbox")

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
local migrator
local order, before = {}, {}
local function snapshot()
  local map = {}
  for _, line in ipairs(migrator:status()) do map[line.id] = line.state ~= "pending" end
  return map
end
-- What a failed run leaves behind, as data: the reason of the error, the migration it names, and the migrations that were
-- applied (or rolled back) before it, found by comparing the state of the database with the one before the run.
local function failure_of(err)
  local context = type(err) == "table" and type(err.context) == "table" and err.context or {}
  local done = {}
  if migrator and action ~= "status" then
    local ok, after = pcall(snapshot)
    if ok then
      for position = 1, #order do
        local id = order[position]
        if action == "apply" and after[id] and not before[id] then done[#done + 1] = id end
        if action == "rollback" and before[id] and not after[id] then table.insert(done, 1, id) end
      end
    end
  end
  -- The cause is named by its class and its codes, or by its line in a migration file, never by its message: a
  -- database message can quote a value of a tuple (OQ-111).
  local cause, named = type(err) == "table" and err.cause, nil
  if type(cause) == "table" and type(cause.code) == "string" then
    local codes, detail = {}, type(cause.context) == "table" and cause.context or {}
    if detail.reason then codes[#codes + 1] = tostring(detail.reason) end
    if detail.sqlstate then codes[#codes + 1] = "SQLSTATE " .. tostring(detail.sqlstate) end
    if detail.native_code then codes[#codes + 1] = "code " .. tostring(detail.native_code) end
    named = cause.code .. (#codes > 0 and " (" .. table.concat(codes, ", ") .. ")" or "")
  elseif type(cause) == "string" then
    local position = cause:match("^(%d[%w_]*%.lua:%d+):")
    named = position and ("at " .. position) or nil
  end
  return {
    cause = named,
    message = type(err) == "table" and err.message or tostring(err),
    reason = context.reason, id = context.id, name = context.name,
    applied_statements = context.applied_statements and json.array(context.applied_statements), done = json.array(done),
  }
end
local ok, failure = pcall(reactor.run, function()
  local connection
  local ran, result = pcall(function()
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
    connection = require("hecate." .. drivers[scheme]).connect(url)
    migrator = migration.Migrator({ connection = connection, migrations = migrations })
    if action ~= "status" then
      for _, line in ipairs(migrator:status()) do order[#order + 1] = line.id end
      before = snapshot()
    end
    if action == "status" then return { migrations = json.array(migrator:status()) } end
    if action == "apply" then return { applied = json.array(migrator:apply({ to = os.getenv("HECATE_CLI_TO") })) } end
    return { rolled_back = json.array(migrator:rollback({ steps = math.tointeger(tonumber(os.getenv("HECATE_CLI_STEPS"))) })) }
  end)
  if not ran then result = { failure = failure_of(result) } end
  if connection then pcall(connection.close, connection) end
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
---@field read async fun(path: string): string?  the text of a file, nil when it does not exist

local function project_directory(context)
  return (context.runtime.project_dir or "."):gsub("/+$", "")
end

--- Whether `path` is absolute, on POSIX or on Windows (a drive letter or a leading backslash).
local function is_absolute(path) return path:match("^[/\\]") ~= nil or path:match("^%a:[/\\]") ~= nil end

--- Reads the database file named by `database_file` in the manifest: a Lua file that returns `{ url = "<URL>" }`,
--- evaluated in an empty environment. The text is never quoted in an error (it holds a secret).
--- Complexity: time O(n), space O(n)
--- n bytes of the source
---@param source string
---@param name string  the name of the file, for the messages
---@return string url
function M.parse_database_file(source, name)
  local chunk = load(source, "=" .. name, "t", {})
  if not chunk then error(core.ConfigurationError({ message = name .. ": the file is not valid Lua" }), 0) end
  local ok, result = sandbox.run(chunk)
  if not ok then error(core.ConfigurationError({ message = name .. ": the file raised an error" }), 0) end
  if type(result) ~= "table" or type(result.url) ~= "string" or result.url == "" then
    error(core.ConfigurationError({ message = name .. ": the file must return { url = \"<connection URL>\" }" }), 0)
  end
  for key in pairs(result) do
    if key ~= "url" then error(core.ConfigurationError({ message = name .. ": unknown key '" .. tostring(key) .. "', only `url` is read" }), 0) end
  end
  return result.url
end

--- The connection URL, by precedence: `--database`, then the file named by `database_file` in `hecate.project.lua`, then the
--- variable `HECATE_DATABASE_URL`. Returns nil when there is none; raises `ConfigurationError` when the manifest or the
--- file is unusable.
--- Complexity: time O(n), space O(n)
--- n bytes of the manifest and of the database file
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return string? url
function M.database_url(context, dependencies)
  local given = context.arguments.options.database --[[@as string?]]
  if given ~= nil and given ~= "" then return given end
  local base = project_directory(context)
  local from_file = dependencies.run(function()
    local text = dependencies.read(base .. "/hecate.project.lua")
    if text == nil then return nil end
    local file = manifest_module.parse(text).database_file
    if file == nil then return nil end
    local body = dependencies.read(is_absolute(file) and file or (base .. "/" .. file))
    if body == nil then
      error(core.ConfigurationError({ message = "hecate.project.lua: database_file '" .. file .. "' does not exist" }), 0)
    end
    return M.parse_database_file(body, file)
  end)
  if from_file ~= nil then return from_file end
  return dependencies.getenv(M.DATABASE_VARIABLE)
end

--- The parts of a connection URL that must not be shown: the password (raw and percent-decoded) and a `password` query
--- parameter. Used to clean the messages that come back from the child (a driver may quote the URL it failed on).
---@param database string
---@return string[] secrets
local function secrets_of(database)
  local found = {}
  local function add(value)
    if value and value ~= "" then found[#found + 1] = value end
  end
  local rest = database:match("^[%a][%w+.-]*://(.*)$") or ""
  -- The second reading covers a password with an unencoded `/`, `?` or `#`, which ends the authority too soon.
  for _, part in ipairs({ rest:match("^[^/?#]*"), rest }) do
    local userinfo = part:match("^(.*)@")
    local password = userinfo and userinfo:match("^[^:]*:(.*)$")
    add(password)
    if password then add((password:gsub("%%(%x%x)", function(hex) return string.char(tonumber(hex, 16)) end))) end
  end
  for value in database:gmatch("[?&;]password=([^&#;]*)") do add(value) end
  table.sort(found, function(a, b) return #a > #b end)
  return found
end

--- Replaces every occurrence of the secrets of `database`, and the URL itself, in `text`.
---@param text string
---@param database string
---@return string
local function redact(text, database)
  local function replace(subject, needle, with)
    local out, position = {}, 1
    while true do
      local first, last = subject:find(needle, position, true)
      if not first then break end
      out[#out + 1] = subject:sub(position, first - 1)
      out[#out + 1] = with
      position = last + 1
    end
    out[#out + 1] = subject:sub(position)
    return table.concat(out)
  end
  local secrets = secrets_of(database)
  local masked = database
  for _, secret in ipairs(secrets) do masked = replace(masked, secret, "***") end
  text = replace(text, database, masked)
  for _, secret in ipairs(secrets) do text = replace(text, secret, "***") end
  return text
end

local SCHEMES = { postgresql = "postgresql", postgres = "postgresql", mysql = "mysql", mariadb = "mysql", sqlite = "sqlite" }

--- The text of a failed run (the `failure` the child wrote): what was done, which migration failed and why, with the hint
--- that fits the reason.
---@param failure table
---@param verb string  `applied` or `rolled back`
---@param command string
---@return string
local function describe_failure(failure, verb, command)
  local done = failure.done or {}
  local head = #done > 0 and (verb .. " " .. table.concat(done, ", ") .. "; ") or ""
  local lines = { string.format("hecate %s: %s%s failed: %s", command, head, failure.id and tostring(failure.id) or "the run", failure.message or "") }
  if failure.cause then lines[#lines + 1] = "cause: " .. tostring(failure.cause) end
  local named = failure.name and (tostring(failure.name) .. " (" .. tostring(failure.id) .. ")") or tostring(failure.id)
  if failure.reason == "checksum_mismatch" then
    lines[#lines + 1] = "hint: write a new migration instead of editing an applied one (`hecate migrate new <name>`)"
  elseif failure.reason == "irreversible" then
    lines[#lines + 1] = "hint: migration " .. named .. " has no `down`: add one to its file, or roll back fewer migrations"
  elseif failure.reason == "unknown_target" then
    lines[#lines + 1] = "hint: see `hecate migrate status` for the identifiers"
  end
  local statements = failure.applied_statements
  if type(statements) == "table" and #statements > 0 then
    lines[#lines + 1] = string.format("%d statement%s of it ran before the failure and stay in the database", #statements, #statements == 1 and "" or "s")
  end
  return table.concat(lines, "\n")
end

--- Reports the failure the child wrote and returns the exit code (1).
local function report_failure(failure, database, context, verb, key, command)
  failure.message = redact(tostring(failure.message or ""), database)
  if type(failure.applied_statements) == "table" then
    for index, statement in ipairs(failure.applied_statements) do failure.applied_statements[index] = redact(tostring(statement), database) end
  end
  if context.json then
    context.emit({ ok = false, reason = failure.reason, message = failure.message, id = failure.id, name = failure.name,
      cause = failure.cause, [key] = failure.done or {}, applied_statements = failure.applied_statements }, "")
  else
    context.print_error(describe_failure(failure, verb, command))
  end
  return 1
end

local function plural(count, noun) return count .. " " .. noun .. (count == 1 and "" or "s") end

--- Runs `action` in the child and returns its decoded result and the URL. Returns nil and the exit code when it is a usage
--- error.
---@return any result
---@return string|integer database_or_code
local function through_child(name, action, context, dependencies, extra)
  local options = context.arguments.options
  if #context.arguments.positionals > 0 then
    context.print_error("hecate " .. name .. ": takes no argument")
    return nil, 2
  end
  local found, database = pcall(M.database_url, context, dependencies)
  if not found then
    context.print_error("hecate " .. name .. ": " .. (type(database) == "table" and database.message or tostring(database)))
    return nil, 1
  end
  if database == nil or database == "" then
    context.print_error("hecate " .. name .. ": no database: pass --database=<url>, name a file with `database_file` in hecate.project.lua, or set " .. M.DATABASE_VARIABLE .. " (for example postgresql://user@localhost/app)")
    return nil, 1
  end
  local scheme = (database:match("^([%a][%w+.-]*)://") or ""):lower()
  if not SCHEMES[scheme] then
    -- The URL is not echoed: it may hold credentials.
    context.print_error("hecate " .. name .. ": the URL has no known scheme; expected postgresql://, mysql://, mariadb:// or sqlite://")
    return nil, 2
  end
  local environment = {
    HECATE_CLI_ACTION = action,
    HECATE_CLI_DIRECTORY = (options.directory --[[@as string?]]) or "migrations",
    HECATE_CLI_DATABASE = database,
  }
  for key, value in pairs(extra or {}) do environment[key] = value end
  local ok, result = pcall(dependencies.run, function()
    return project_process.run(context, dependencies, M.CHILD_PROGRAM, environment, "the migrations")
  end)
  if not ok then
    local text = type(result) == "table" and result.message or result
    local driver = type(text) == "string" and text:match("module 'hecate%.(%a+)' not found")
    if driver == "postgresql" or driver == "mysql" or driver == "sqlite" then
      error(core.ConfigurationError({ message = "the driver module 'hecate." .. driver .. "' is not installed: add `hecate-" .. driver .. "` to the dependencies of the manifest, then run `hecate install`" }), 0)
    end
    -- A driver may quote the URL, password included, in its failure: it does not reach the terminal or a CI log.
    if type(result) == "table" and type(result.message) == "string" then
      error(core.ConfigurationError({ message = redact(result.message, database), context = result.context }), 0)
    end
    error(redact(tostring(result), database), 0)
  end
  return dependencies.decode(result.stdout), database
end

--- `hecate migrate status`: every migration with its state; exit 1 when one was edited after it was applied or is gone.
--- Complexity: time O(n), space O(n)
--- n number of migrations reported
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.status(context, dependencies)
  local result, database = through_child("migrate status", "status", context, dependencies)
  if not result then return database --[[@as integer]] end
  if result.failure then return report_failure(result.failure, database --[[@as string]], context, "applied", "applied", "migrate status") end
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
--- Complexity: time O(n), space O(n)
--- n number of migrations reported
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.apply(context, dependencies)
  local word = context.arguments.positionals[1]
  if word then
    context.print_error("hecate migrate: unknown subcommand '" .. word .. "' (status, rollback, new); `hecate migrate` takes no argument")
    return 2
  end
  local result, database = through_child("migrate", "apply", context, dependencies, { HECATE_CLI_TO = context.arguments.options.to })
  if not result then return database --[[@as integer]] end
  if result.failure then return report_failure(result.failure, database --[[@as string]], context, "applied", "applied", "migrate") end
  if #result.applied == 0 then
    context.emit({ ok = true, applied = result.applied }, "Nothing to apply: the database is up to date.")
    return 0
  end
  local lines = {}
  for _, id in ipairs(result.applied) do lines[#lines + 1] = "applied " .. id end
  lines[#lines + 1] = plural(#result.applied, "migration") .. " applied"
  context.emit({ ok = true, applied = result.applied }, table.concat(lines, "\n"))
  return 0
end

--- `hecate migrate rollback [--steps=<n>]`: undoes the latest applied migrations (one by default), newest first.
--- Complexity: time O(n), space O(n)
--- n number of migrations reported
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.rollback(context, dependencies)
  local steps = (context.arguments.options.steps --[[@as string?]]) or "1"
  if not steps:match("^%d+$") or #steps > 9 or tonumber(steps) < 1 then
    context.print_error("hecate migrate rollback: --steps is a positive integer, got '" .. steps .. "'")
    return 2
  end
  if not context.json then
    local resolved, target = pcall(M.database_url, context, dependencies)
    if resolved and target and target ~= "" and SCHEMES[(target:match("^([%a][%w+.-]*)://") or ""):lower()] then
      context.print("rolling back on " .. redact(target, target))
    end
  end
  local result, database = through_child("migrate rollback", "rollback", context, dependencies, { HECATE_CLI_STEPS = steps })
  if not result then return database --[[@as integer]] end
  if result.failure then return report_failure(result.failure, database --[[@as string]], context, "rolled back", "rolled_back", "migrate rollback") end
  if #result.rolled_back == 0 then
    context.emit({ ok = true, rolled_back = result.rolled_back }, "Nothing to roll back: no migration is applied.")
    return 0
  end
  local lines = {}
  for _, id in ipairs(result.rolled_back) do lines[#lines + 1] = "rolled back " .. id end
  lines[#lines + 1] = plural(#result.rolled_back, "migration") .. " rolled back"
  context.emit({ ok = true, rolled_back = result.rolled_back }, table.concat(lines, "\n"))
  return 0
end

--- The text of a new migration file.
--- Complexity: time O(n), space O(n)
--- n bytes of the class name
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

--- `hecate migrate new [<name>]`: writes `migrations/<UTC timestamp>_<name>.lua`, or `<UTC timestamp>.lua` without a name.
--- Complexity: time O(1), space O(1)
---@param context hecate.cli.Context
---@param dependencies hecate.cli.MigrateDependencies
---@return integer exit_code
function M.new(context, dependencies)
  local positionals = context.arguments.positionals
  if #positionals > 1 then
    context.print_error("hecate migrate new: takes at most one name, for example `hecate migrate new create_users`")
    return 2
  end
  local name = positionals[1]
  if name ~= nil and not name:match("^[a-z][a-z0-9_]*$") then
    context.print_error("hecate migrate new: '" .. name .. "' is not a name: use lower case letters, digits and underscores, starting with a letter")
    return 2
  end
  if name ~= nil and #name > 64 then
    context.print_error("hecate migrate new: the name is at most 64 characters long (got " .. #name .. ")")
    return 2
  end
  local directory = (context.arguments.options.directory --[[@as string?]]) or "migrations"
  local identifier = os.date("!%Y%m%d%H%M%S", dependencies.now())
  local relative = directory .. "/" .. identifier .. (name and ("_" .. name) or "") .. ".lua"
  local base = is_absolute(directory) and "" or (project_directory(context) .. "/")
  -- Without a name the class is called after the identifier (`Migration20261224000000`).
  local class_name = name and name:gsub("_?(%l)([%l%d]*)", function(first, rest) return first:upper() .. rest end)
    or ("Migration" .. identifier)
  dependencies.run(function()
    if dependencies.exists(base .. relative) then
      error(core.ConfigurationError({ message = relative .. " already exists" }), 0)
    end
    dependencies.make_directory(base .. directory)
    dependencies.write(base .. relative, M.template(class_name))
  end)
  context.emit({ ok = true, file = relative }, "created " .. relative .. "\nedit it, then run `hecate migrate`")
  return 0
end

--- Runs the command `name` (`migrate`, `migrate status`, ...).
--- Complexity: time O(n), space O(n)
--- n number of migrations reported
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
--- Complexity: time O(1), space O(1)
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
    read = function(path)
      if not reactor.fs.stat(path) then return nil end
      return reactor.fs.read_file(path)
    end,
  }
end

local DATABASE = { name = "database", takes_value = true, value = "url", summary = "Connection URL (default: the file named by `database_file` in hecate.project.lua, else the variable " .. M.DATABASE_VARIABLE .. "; an option shows in the process list)" }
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
    usage = "[<name>]",
    options = { DIRECTORY },
    run = function(context) return M.new(context, M.real_dependencies(context)) end,
  },
}

return M
