local test = require("hecate.test")
local app = require("hecate.cli.app")
local migrate = require("hecate.cli.commands.migrate")
local T = test.Case("CliMigrateCommandTest")

local runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = "/project", lua_interpreter = "lua" }

--- Fake dependencies: `calls` records the child processes, `reply` is what the child writes on standard output.
local function dependencies(options)
  options = options or {}
  local calls, written = {}, {}
  local deps = {
    calls = calls,
    written = written,
    environment = options.environment or {},
    getenv = function(name) return (options.environment or {})[name] end,
    run = function(task) return task() end,
    run_process = function(program, args, process_options)
      calls[#calls + 1] = { program = program, args = args, env = process_options.env, cwd = process_options.cwd }
      return { code = options.code or 0, stdout = options.reply or "{}", stderr = options.stderr or "" }
    end,
    decode = function(text) return { text = text } end,
    interpreter = "lua",
    now = function() return 1798070400 end, -- 2026-12-24 00:00:00 UTC
    read = function(path) return options.files and options.files[path] end,
    write = function(path, text) written[path] = text end,
    make_directory = function(path) written[path] = true end,
    exists = function(path) return options.files ~= nil and options.files[path] ~= nil end,
  }
  if options.decode then deps.decode = options.decode end
  return deps
end

local function run(args, deps)
  local out, err = {}, {}
  local commands = {}
  for _, command in ipairs(migrate.commands) do
    commands[#commands + 1] = setmetatable({ run = function(context) return migrate.run(command.name, context, deps) end }, { __index = command })
  end
  local code = app.run(args, {
    commands = commands, runtime = runtime,
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
    encode_json = function(value) return "json:" .. tostring(value.ok) end,
  })
  return code, table.concat(out, "\n"), table.concat(err, "\n")
end

local URL = "postgresql://user:secret@localhost/app"

function T:test_the_four_commands_are_declared()
  local names = {}
  for _, command in ipairs(migrate.commands) do names[#names + 1] = command.name end
  table.sort(names)
  self:assert_equal("migrate,migrate new,migrate rollback,migrate status", table.concat(names, ","))
end

function T:test_status_lists_every_migration_with_its_state()
  local reply = "status"
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = URL }, reply = reply,
    decode = function(text)
      self:assert_equal(reply, text)
      return { migrations = {
        { id = "20261220000001", name = "create_users", state = "applied", applied_at = "2026-12-20 10:00:00" },
        { id = "20261221000001", name = "add_email", state = "pending" },
        { id = "20261222000001", name = "edited", state = "changed" },
      } }
    end,
  })
  local code, out = run({ "migrate", "status" }, deps)
  self:assert_equal(1, code, "a changed migration fails the status")
  self:assert_true(out:find("applied%s+20261220000001%s+create_users%s+2026%-12%-20 10:00:00") ~= nil, out)
  self:assert_true(out:find("pending%s+20261221000001%s+add_email") ~= nil, out)
  self:assert_true(out:find("1 applied, 1 pending, 1 changed, 0 missing", 1, true) ~= nil, out)
end

function T:test_status_succeeds_when_nothing_is_wrong()
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = URL },
    decode = function() return { migrations = { { id = "1", name = "a", state = "pending" } } } end,
  })
  local code, out = run({ "migrate", "status" }, deps)
  self:assert_equal(0, code)
  self:assert_true(out:find("0 applied, 1 pending, 0 changed, 0 missing", 1, true) ~= nil, out)
end

function T:test_the_child_gets_the_action_the_directory_and_the_url_through_the_environment()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { migrations = {} } end })
  run({ "migrate", "status", "--directory=db/migrations" }, deps)
  self:assert_equal(1, #deps.calls)
  local call = deps.calls[1]
  self:assert_equal("/project", call.cwd)
  self:assert_equal("status", call.env.HECATE_CLI_ACTION)
  self:assert_equal("db/migrations", call.env.HECATE_CLI_DIRECTORY)
  self:assert_equal(URL, call.env.HECATE_CLI_DATABASE)
  for _, argument in ipairs(call.args) do
    self:assert_true(argument:find("secret", 1, true) == nil, "the password is not in the arguments")
  end
end

function T:test_the_option_database_wins_over_the_environment()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { migrations = {} } end })
  run({ "migrate", "status", "--database=sqlite:///x.db" }, deps)
  self:assert_equal("sqlite:///x.db", deps.calls[1].env.HECATE_CLI_DATABASE)
end

function T:test_without_a_database_url_nothing_runs_and_the_message_says_where_to_put_it()
  local deps = dependencies()
  local code, _, err = run({ "migrate", "status" }, deps)
  self:assert_equal(1, code)
  self:assert_equal(0, #deps.calls)
  self:assert_true(err:find("HECATE_DATABASE_URL", 1, true) ~= nil, err)
  self:assert_true(err:find("--database", 1, true) ~= nil, err)
end

function T:test_apply_reports_what_it_applied()
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = URL },
    decode = function() return { applied = { "20261221000001", "20261222000001" } } end,
  })
  local code, out = run({ "migrate", "--to=20261222000001" }, deps)
  self:assert_equal(0, code)
  self:assert_equal("apply", deps.calls[1].env.HECATE_CLI_ACTION)
  self:assert_equal("20261222000001", deps.calls[1].env.HECATE_CLI_TO)
  self:assert_true(out:find("applied 20261221000001", 1, true) ~= nil, out)
  self:assert_true(out:find("2 migration(s) applied", 1, true) ~= nil, out)
end

function T:test_apply_with_nothing_pending_says_so()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { applied = {} } end })
  local code, out = run({ "migrate" }, deps)
  self:assert_equal(0, code)
  self:assert_equal("Nothing to apply: the database is up to date.", out)
end

function T:test_rollback_takes_steps_and_defaults_to_one()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { rolled_back = { "2", "1" } } end })
  local code, out = run({ "migrate", "rollback", "--steps=2" }, deps)
  self:assert_equal(0, code)
  self:assert_equal("rollback", deps.calls[1].env.HECATE_CLI_ACTION)
  self:assert_equal("2", deps.calls[1].env.HECATE_CLI_STEPS)
  self:assert_true(out:find("rolled back 2", 1, true) ~= nil, out)
  local again = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { rolled_back = { "2" } } end })
  run({ "migrate", "rollback" }, again)
  self:assert_equal("1", again.calls[1].env.HECATE_CLI_STEPS)
end

function T:test_steps_must_be_a_positive_integer()
  for _, value in ipairs({ "0", "-1", "two", "1.5" }) do
    local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL } })
    local code, _, err = run({ "migrate", "rollback", "--steps=" .. value }, deps)
    self:assert_equal(2, code, value)
    self:assert_equal(0, #deps.calls)
    self:assert_true(err:find("--steps", 1, true) ~= nil, err)
  end
end

function T:test_a_failing_child_is_reported_with_what_it_wrote()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, code = 3, stderr = "migration: 1 (a) failed on up\n" })
  local code, _, err = run({ "migrate" }, deps)
  self:assert_equal(1, code)
  self:assert_true(err:find("failed on up", 1, true) ~= nil, err)
end

function T:test_new_writes_a_timestamped_file_from_the_template()
  local deps = dependencies()
  local code, out = run({ "migrate", "new", "create_users" }, deps)
  self:assert_equal(0, code)
  self:assert_equal(0, #deps.calls, "no database is needed")
  local path = "/project/migrations/20261224000000_create_users.lua"
  self:assert_true(type(deps.written[path]) == "string", "the file is written")
  self:assert_true(deps.written["/project/migrations"] ~= nil, "the directory is made")
  self:assert_true(deps.written[path]:find('core.class("CreateUsers", migration.Migration)', 1, true) ~= nil, deps.written[path])
  self:assert_true(deps.written[path]:find("function CreateUsers:up(context)", 1, true) ~= nil)
  self:assert_true(deps.written[path]:find("function CreateUsers:down(context)", 1, true) ~= nil)
  self:assert_true(out:find("migrations/20261224000000_create_users.lua", 1, true) ~= nil, out)
end

function T:test_the_file_of_a_new_migration_loads_as_a_migration()
  local deps = dependencies()
  run({ "migrate", "new", "add_email_to_users" }, deps)
  local text = deps.written["/project/migrations/20261224000000_add_email_to_users.lua"]
  local migration = require("hecate.migration")
  local loaded = migration.from_source("20261224000000_add_email_to_users.lua", text)
  self:assert_equal("add_email_to_users", loaded.name)
end

function T:test_new_refuses_a_bad_name_and_an_existing_file()
  local deps = dependencies()
  for _, name in ipairs({ "Create", "1abc", "a-b", "a b", "../x" }) do
    local code, _, err = run({ "migrate", "new", name }, deps)
    self:assert_equal(2, code, name)
    self:assert_true(err:find("lower case", 1, true) ~= nil, err)
  end
  local code = run({ "migrate", "new" }, deps)
  self:assert_equal(2, code)
  local existing = dependencies({ files = { ["/project/migrations/20261224000000_x.lua"] = "old" } })
  local failed, _, err = run({ "migrate", "new", "x" }, existing)
  self:assert_equal(1, failed)
  self:assert_true(err:find("already exists", 1, true) ~= nil, err)
end

return T
