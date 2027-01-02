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
    encode_json = function(value)
      deps.last_json = value
      return "json:" .. tostring(value.ok)
    end,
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

local MANIFEST = 'return { name = "app", database_file = "secrets/database.lua" }'
local FILE_URL = "postgresql://app@db.example/from_file"

local function database_of(deps) return deps.calls[1].env.HECATE_CLI_DATABASE end

function T:test_the_database_file_of_the_manifest_beats_the_variable()
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = URL },
    files = { ["/project/hecate.project.lua"] = MANIFEST, ["/project/secrets/database.lua"] = 'return { url = "' .. FILE_URL .. '" }' },
    decode = function() return { migrations = {} } end,
  })
  self:assert_equal(0, (run({ "migrate", "status" }, deps)))
  self:assert_equal(FILE_URL, database_of(deps))
end

function T:test_the_database_option_beats_the_database_file()
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = URL },
    files = { ["/project/hecate.project.lua"] = MANIFEST, ["/project/secrets/database.lua"] = 'return { url = "' .. FILE_URL .. '" }' },
    decode = function() return { migrations = {} } end,
  })
  self:assert_equal(0, (run({ "migrate", "status", "--database=sqlite://option.db" }, deps)))
  self:assert_equal("sqlite://option.db", database_of(deps))
end

function T:test_a_manifest_without_database_file_falls_back_to_the_variable()
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = URL },
    files = { ["/project/hecate.project.lua"] = 'return { name = "app" }' },
    decode = function() return { migrations = {} } end,
  })
  self:assert_equal(0, (run({ "migrate", "status" }, deps)))
  self:assert_equal(URL, database_of(deps))
end

function T:test_a_missing_or_bad_database_file_stops_before_the_child_and_never_quotes_the_file()
  local missing = dependencies({ files = { ["/project/hecate.project.lua"] = MANIFEST } })
  local code, _, err = run({ "migrate", "status" }, missing)
  self:assert_equal(1, code)
  self:assert_equal(0, #missing.calls)
  self:assert_true(err:find("database_file 'secrets/database.lua' does not exist", 1, true) ~= nil, err)
  for _, body in ipairs({ "return 3", "return { url = 4 }", 'return { url = "x", extra = 1 }', 'error("s3cret")', "return {" }) do
    local deps = dependencies({ files = { ["/project/hecate.project.lua"] = MANIFEST, ["/project/secrets/database.lua"] = body } })
    local failed, _, message = run({ "migrate", "status" }, deps)
    self:assert_equal(1, failed, body)
    self:assert_equal(0, #deps.calls, body)
    self:assert_true(message:find("s3cret", 1, true) == nil, message)
  end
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
  self:assert_true(out:find("2 migrations applied", 1, true) ~= nil, out)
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
  self:assert_true(out:find("edit it, then run `hecate migrate`", 1, true) ~= nil, out)
end

function T:test_the_file_of_a_new_migration_loads_as_a_migration()
  local deps = dependencies()
  run({ "migrate", "new", "add_email_to_users" }, deps)
  local text = deps.written["/project/migrations/20261224000000_add_email_to_users.lua"]
  local migration = require("hecate.migration")
  local loaded = migration.from_source("20261224000000_add_email_to_users.lua", text)
  self:assert_equal("add_email_to_users", loaded.name)
end

function T:test_new_without_a_name_writes_a_file_named_by_its_identifier_only()
  local deps = dependencies()
  local code, out = run({ "migrate", "new" }, deps)
  self:assert_equal(0, code)
  local path = "/project/migrations/20261224000000.lua"
  local text = deps.written[path]
  self:assert_true(type(text) == "string", "the file is written")
  self:assert_true(text:find('core.class("Migration20261224000000", migration.Migration)', 1, true) ~= nil, text)
  self:assert_true(out:find("migrations/20261224000000.lua", 1, true) ~= nil, out)
  local loaded = require("hecate.migration").from_source("20261224000000.lua", text)
  self:assert_equal("20261224000000", loaded.id)
  self:assert_equal("", loaded.name)
end

function T:test_new_refuses_a_bad_name_and_an_existing_file()
  local deps = dependencies()
  for _, name in ipairs({ "Create", "1abc", "a-b", "a b", "../x" }) do
    local code, _, err = run({ "migrate", "new", name }, deps)
    self:assert_equal(2, code, name)
    self:assert_true(err:find("lower case", 1, true) ~= nil, err)
  end
  local code = run({ "migrate", "new", "a", "b" }, deps)
  self:assert_equal(2, code)
  local existing = dependencies({ files = { ["/project/migrations/20261224000000_x.lua"] = "old" } })
  local failed, _, err = run({ "migrate", "new", "x" }, existing)
  self:assert_equal(1, failed)
  self:assert_true(err:find("already exists", 1, true) ~= nil, err)
end

function T:test_the_password_does_not_reach_the_error_message()
  local url = "postgresql://app:p%40ss%2Fw0rd@db.example/app?sslmode=require&password=q9"
  local stderr = "connect failed for " .. url .. " (password p@ss/w0rd, also p%40ss%2Fw0rd and q9)\n"
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = url }, code = 1, stderr = stderr })
  local code, _, err = run({ "migrate" }, deps)
  self:assert_equal(1, code)
  self:assert_true(err:find("connect failed", 1, true) ~= nil, err)
  for _, secret in ipairs({ "p%40ss", "%2Fw0rd", "p@ss", "w0rd", "q9" }) do
    self:assert_true(err:find(secret, 1, true) == nil, secret .. " leaked: " .. err)
  end
  self:assert_true(err:find("db.example", 1, true) ~= nil, "the host stays: " .. err)
end

function T:test_steps_and_names_have_a_length_limit()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL } })
  local code = run({ "migrate", "rollback", "--steps=99999999999999999999" }, deps)
  self:assert_equal(2, code)
  self:assert_equal(0, #deps.calls)
  local long = dependencies()
  local failed, _, err = run({ "migrate", "new", ("a"):rep(65) }, long)
  self:assert_equal(2, failed)
  self:assert_true(err:find("64", 1, true) ~= nil, err)
end

local function failing(failure, extra)
  local options = { environment = { HECATE_DATABASE_URL = URL }, decode = function() return { failure = failure } end }
  for key, value in pairs(extra or {}) do options[key] = value end
  return dependencies(options)
end

function T:test_a_failed_run_says_what_was_applied_and_which_migration_failed()
  local deps = failing({ message = "migration: 3 (add_email) failed on up", reason = "failed", id = "3", name = "add_email", done = { "1", "2" } })
  local code, out, err = run({ "migrate" }, deps)
  self:assert_equal(1, code)
  self:assert_equal("", out)
  self:assert_true(err:find("applied 1, 2; 3 failed: migration: 3 (add_email) failed on up", 1, true) ~= nil, err)
end

function T:test_a_failed_run_with_nothing_applied_does_not_claim_otherwise()
  local deps = failing({ message = "boom", reason = "failed", id = "3", name = "c", done = {} })
  local _, _, err = run({ "migrate" }, deps)
  self:assert_true(err:find("3 failed: boom", 1, true) ~= nil, err)
  self:assert_true(err:find("applied", 1, true) == nil, err)
end

function T:test_a_failed_rollback_says_what_was_rolled_back()
  local deps = failing({ message = "boom", reason = "failed", id = "2", name = "b", done = { "3" } })
  local code, _, err = run({ "migrate", "rollback", "--steps=2" }, deps)
  self:assert_equal(1, code)
  self:assert_true(err:find("rolled back 3; 2 failed: boom", 1, true) ~= nil, err)
end

function T:test_each_reason_has_a_hint()
  local cases = {
    { { reason = "checksum_mismatch", id = "1", name = "a" }, "write a new migration instead of editing an applied one" },
    { { reason = "irreversible", id = "7", name = "drop_users" }, "drop_users" },
    { { reason = "unknown_target", id = "9" }, "`hecate migrate status`" },
  }
  for _, case in ipairs(cases) do
    local failure = case[1]
    failure.message = "m"
    failure.done = {}
    local _, _, err = run({ "migrate" }, failing(failure))
    self:assert_true(err:find(case[2], 1, true) ~= nil, failure.reason .. ": " .. err)
  end
  local _, _, err = run({ "migrate", "rollback" }, failing({ message = "m", reason = "irreversible", id = "7", name = "drop_users", done = {} }))
  self:assert_true(err:find("has no `down`", 1, true) ~= nil, err)
end

function T:test_a_failure_keeps_the_password_out_and_json_carries_the_reason()
  local url = "postgresql://app:p%40ss@db.example/app"
  local failure = { message = "cannot connect to " .. url .. " (p@ss)", reason = "failed", id = "3", name = "c", done = { "1" }, applied_statements = { "CREATE TABLE t (p@ss)" } }
  local deps = failing(failure, { environment = { HECATE_DATABASE_URL = url } })
  local _, _, err = run({ "migrate" }, deps)
  self:assert_true(err:find("p@ss", 1, true) == nil and err:find("p%40ss", 1, true) == nil, err)
  local again = failing({ message = "x p@ss", reason = "checksum_mismatch", id = "3", name = "c", done = { "1" } }, { environment = { HECATE_DATABASE_URL = url } })
  local code, out = run({ "migrate", "--json" }, again)
  self:assert_equal(1, code)
  self:assert_equal("json:false", out)
  self:assert_equal(false, again.last_json.ok)
  self:assert_equal("checksum_mismatch", again.last_json.reason)
  self:assert_equal("1", again.last_json.applied[1])
  self:assert_true(again.last_json.message:find("p@ss", 1, true) == nil, again.last_json.message)
end

function T:test_the_scheme_is_checked_before_the_child_starts()
  for _, url in ipairs({ "localhost/app", "oracle://admin:hunter2@host/app", "admin:hunter2@host" }) do
    local deps = dependencies({ environment = { HECATE_DATABASE_URL = url } })
    local code, _, err = run({ "migrate", "status" }, deps)
    self:assert_equal(2, code, url)
    self:assert_equal(0, #deps.calls)
    self:assert_true(err:find("the URL has no known scheme; expected postgresql://, mysql://, mariadb:// or sqlite://", 1, true) ~= nil, err)
    self:assert_true(err:find("hunter2", 1, true) == nil and err:find("admin", 1, true) == nil, "no userinfo: " .. err)
  end
  for _, url in ipairs({ "POSTGRES://u@h/d", "mariadb://u@h/d", "sqlite:///x.db" }) do
    local deps = dependencies({ environment = { HECATE_DATABASE_URL = url }, decode = function() return { migrations = {} } end })
    self:assert_equal(0, (run({ "migrate", "status" }, deps)), url)
  end
end

function T:test_a_missing_driver_module_names_the_rock_to_add()
  local deps = dependencies({
    environment = { HECATE_DATABASE_URL = "mariadb://u:hunter2@h/d" }, code = 1,
    stderr = "lua: module 'hecate.mysql' not found:\n\tno field package.preload['hecate.mysql']\n",
  })
  local code, _, err = run({ "migrate" }, deps)
  self:assert_equal(1, code)
  self:assert_true(err:find("add `hecate-mysql` to the dependencies of the manifest, then run `hecate install`", 1, true) ~= nil, err)
  self:assert_true(err:find("hunter2", 1, true) == nil, err)
end

function T:test_a_mistyped_subcommand_is_named()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL } })
  local code, _, err = run({ "migrate", "statsu" }, deps)
  self:assert_equal(2, code)
  self:assert_equal(0, #deps.calls)
  self:assert_true(err:find("unknown subcommand 'statsu' (status, rollback, new); `hecate migrate` takes no argument", 1, true) ~= nil, err)
end

function T:test_rollback_with_nothing_applied_says_so()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { rolled_back = {} } end })
  local code, out = run({ "migrate", "rollback" }, deps)
  self:assert_equal(0, code)
  self:assert_true(out:find("Nothing to roll back: no migration is applied.", 1, true) ~= nil, out)
  self:assert_true(out:find("0 migration", 1, true) == nil, out)
end

function T:test_rollback_shows_the_target_without_the_password_and_counts_in_the_singular()
  local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { rolled_back = { "2" } } end })
  local code, out = run({ "migrate", "rollback" }, deps)
  self:assert_equal(0, code)
  self:assert_true(out:find("postgresql://user:***@localhost/app", 1, true) ~= nil, out)
  self:assert_true(out:find("secret", 1, true) == nil, out)
  self:assert_true(out:find("1 migration rolled back", 1, true) ~= nil, out)
  local single = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { applied = { "1" } } end })
  local _, applied = run({ "migrate" }, single)
  self:assert_true(applied:find("1 migration applied", 1, true) ~= nil, applied)
end

function T:test_the_child_program_is_valid_lua()
  self:assert_true(load(migrate.CHILD_PROGRAM, "=child") ~= nil)
end

--- Runs the child program in this process over a fake reactor, codec and driver; returns what it wrote.
local function run_child(files, environment)
  local sql = require("hecate.sql")
  local driver = sql.FakeDriver({ dialect = "sqlite" })
  driver:respond('SELECT "hecate_migrations"', sql.ResultSet({
    columns = { { name = "id" }, { name = "name" }, { name = "checksum" }, { name = "applied_at" } }, rows = {},
  }))
  local written
  local modules = {
    ["hecate.reactor"] = {
      run = function(task) task() end,
      fs = {
        stat = function() return true end,
        list = function()
          local entries = {}
          for name in pairs(files) do entries[#entries + 1] = { name = name } end
          return entries
        end,
        read_file = function(path) return files[path:match("[^/]+$")] end,
      },
    },
    ["hecate.json"] = { array = require("hecate.json").array, encode = function(value) written = value return "" end },
    ["hecate.sqlite"] = { connect = function(url) return driver:connect(url) end },
    ["hecate.migration"] = require("hecate.migration"),
  }
  local variables = { HECATE_CLI_DATABASE = "sqlite://x.db", HECATE_CLI_DIRECTORY = "migrations" }
  for name, value in pairs(environment) do variables[name] = value end
  local env = setmetatable({
    require = function(name) return modules[name] or require(name) end,
    os = { getenv = function(name) return variables[name] end, exit = os.exit },
    io = { stdout = { write = function() end }, stderr = io.stderr },
  }, { __index = _G })
  load(migrate.CHILD_PROGRAM, "=child", "t", env)()
  return written
end

local function failing_file(body)
  return 'local core = require("hecate.core") local migration = require("hecate.migration") '
    .. 'local C = core.class("C", migration.Migration)\nfunction C:up(context)\n' .. body .. '\nend return core.finalise(C)'
end

function T:test_the_child_names_the_class_and_codes_of_the_cause_and_never_its_message()
  local written = run_child({ ["1_a.lua"] = failing_file(
    'error(require("hecate.sql").error_from_sqlstate("23505", { message = "Duplicate entry \'ada@example.org\'", native_code = 1062 }))') },
    { HECATE_CLI_ACTION = "apply" })
  self:assert_equal("hecate.sql.IntegrityViolationError (SQLSTATE 23505, code 1062)", written.failure.cause)
end

function T:test_the_child_gives_only_the_position_of_a_lua_error()
  local written = run_child({ ["1_a.lua"] = failing_file('error("bad tuple ada@example.org")') }, { HECATE_CLI_ACTION = "apply" })
  self:assert_equal("at 1_a.lua:3", written.failure.cause)
end

function T:test_the_cause_of_a_failed_migration_is_shown()
  local failure = { message = "m", reason = "failed", id = "3", name = "c", done = {}, cause = "hecate.sql.SyntaxError (SQLSTATE 42601)" }
  local _, _, err = run({ "migrate" }, failing(failure))
  self:assert_true(err:find("cause: hecate.sql.SyntaxError (SQLSTATE 42601)", 1, true) ~= nil, err)
  local deps = failing(failure)
  run({ "migrate", "--json" }, deps)
  self:assert_equal(failure.cause, deps.last_json.cause)
end

function T:test_absolute_paths_of_windows_are_not_joined_to_the_project()
  local deps = dependencies({ files = {
    ["/project/hecate.project.lua"] = 'return { name = "app", database_file = "C:/secrets/database.lua" }',
    ["C:/secrets/database.lua"] = 'return { url = "' .. FILE_URL .. '" }',
  }, decode = function() return { migrations = {} } end })
  self:assert_equal(0, (run({ "migrate", "status" }, deps)))
  self:assert_equal(FILE_URL, database_of(deps))
  local made = dependencies()
  self:assert_equal(0, (run({ "migrate", "new", "x", "--directory=D:\\db" }, made)))
  self:assert_true(made.written["D:\\db/20261224000000_x.lua"] ~= nil)
end

function T:test_a_password_with_unencoded_delimiters_is_still_masked()
  for _, password in ipairs({ "pa/ss", "pa?ss", "pa#ss" }) do
    local url = "postgresql://app:" .. password .. "@db.example/app"
    local deps = dependencies({ environment = { HECATE_DATABASE_URL = url }, decode = function() return { rolled_back = {} } end })
    local _, out = run({ "migrate", "rollback" }, deps)
    self:assert_true(out:find(password, 1, true) == nil, out)
    self:assert_true(out:find("db.example", 1, true) ~= nil, out)
  end
end

function T:test_the_lists_of_the_result_stay_json_arrays_when_they_are_empty()
  local json = require("hecate.json")
  for action, key in pairs({ status = "migrations", apply = "applied", rollback = "rolled_back" }) do
    local written = run_child({}, { HECATE_CLI_ACTION = action, HECATE_CLI_STEPS = "1" })
    self:assert_true(json.is_array(written[key]), action)
  end
  local failed = run_child({ ["1_a.lua"] = failing_file('context:execute("X") error("no")') }, { HECATE_CLI_ACTION = "apply" })
  self:assert_true(json.is_array(failed.failure.done))
  for command, key in pairs({ apply = "applied", rollback = "rolled_back" }) do
    local empty = json.array({})
    local deps = dependencies({ environment = { HECATE_DATABASE_URL = URL }, decode = function() return { [key] = empty } end })
    run(command == "apply" and { "migrate", "--json" } or { "migrate", "rollback", "--json" }, deps)
    self:assert_true(json.is_array(deps.last_json[key]), command)
  end
end

return T
