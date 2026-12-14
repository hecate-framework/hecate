local test = require("hecate.test")
local app = require("hecate.cli.app")
local doc_command = require("hecate.cli.commands.doc")
local T = test.Case("CliDocCommandTest")
local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local nested = dofile(here .. "/../support/nested_guard.lua")

local runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = "/work/app" }

local function run(args, opts)
  opts = opts or {}
  local seen = { asked = 0 }
  local manifest = opts.manifest or 'return { name = "shop", doc = { guides_dir = "guides", package_name = "shop" } }'
  local dependencies = {
    fs = { read = nested.outside(function(path) if opts.no_manifest then return nil end; return path == "hecate.project.lua" and manifest or nil end) }, -- the real read starts a reactor: valid only outside `run`
    run = nested.run,
    ask = function() seen.asked = seen.asked + 1; return opts.answer == true end,
    generate = function(options, module)
      seen.options = options
      seen.module = module
      return { files = 3, bytes = 30, problems = opts.problems or {}, sites = { { audience = "maintainer", files = 3, bytes = 30, directory = "docs/dist/maintainer" } } }
    end,
  }
  local out, err = {}, {}
  local command = setmetatable({ run = function(context) return doc_command.execute(context, dependencies) end }, { __index = doc_command })
  local code = app.run(args, {
    commands = { command }, runtime = runtime,
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(out, "\n"), table.concat(err, "\n"), seen
end

function T:test_manifest_section_and_flags_reach_the_generator()
  local code, out, _, seen = run({ "doc", "build", "--yes", "--output=site", "--audience=user" })
  self:assert_equal(0, code)
  self:assert_equal("guides", seen.options.guides_dir)
  self:assert_equal("site", seen.options.output_dir)
  self:assert_equal("user", seen.options.audiences[1])
  self:assert_equal("/work/app", seen.options.project_dir)
  self:assert_equal(0, seen.asked)
  self:assert_true(out:find("maintainer", 1, true) ~= nil)
end

function T:test_the_code_reference_asks_and_stops_on_no()
  local code, _, err, seen = run({ "doc", "build" })
  self:assert_equal(1, code)
  self:assert_equal(1, seen.asked)
  self:assert_equal(nil, seen.options)
  self:assert_true(err:find("LuaLS", 1, true) ~= nil)
end

function T:test_a_yes_answer_builds()
  local code, _, _, seen = run({ "doc", "build" }, { answer = true })
  self:assert_equal(0, code)
  self:assert_equal("shop", seen.options.package_name)
end

function T:test_no_question_without_a_code_reference()
  local code, _, _, seen = run({ "doc", "build" }, { manifest = 'return { name = "shop" }' })
  self:assert_equal(0, code)
  self:assert_equal(0, seen.asked)
end

function T:test_problems_fail_the_build()
  local code, out = run({ "doc", "build", "--yes" }, { problems = { "maintainer site: broken link" } })
  self:assert_equal(1, code)
  self:assert_true(out:find("broken link", 1, true) ~= nil)
end

function T:test_an_unknown_audience_is_refused_before_anything_runs()
  local code, _, err, seen = run({ "doc", "build", "--yes", "--audience=staff" })
  self:assert_equal(2, code)
  self:assert_true(err:find("--audience", 1, true) ~= nil)
  self:assert_true(err:find("staff", 1, true) ~= nil)
  self:assert_true(err:find("user", 1, true) ~= nil and err:find("maintainer", 1, true) ~= nil, "the message names the valid ones")
  self:assert_nil(seen.options, "the generator never ran")
  self:assert_equal(0, (select(1, run({ "doc", "build", "--yes", "--audience=user", "--audience=maintainer" }))))
end

function T:test_the_json_result_lists_the_sites()
  local code, out = run({ "doc", "build", "--yes", "--json" })
  self:assert_equal(0, code)
  local json = require("hecate.json")
  local result = json.decode(out)
  self:assert_equal(1, #result.sites)
  self:assert_equal("maintainer", result.sites[1].audience)
  self:assert_equal(3, result.sites[1].files)
  self:assert_equal("docs/dist/maintainer", result.sites[1].directory)
end

function T:test_missing_manifest_is_an_error()
  local code, _, err = run({ "doc", "build" }, { no_manifest = true })
  self:assert_equal(1, code)
  self:assert_true(err:find("hecate.project.lua not found", 1, true) ~= nil)
end

function T:test_the_module_of_the_project_goes_to_the_generator_for_the_configuration_reference()
  local _, _, _, seen = run({ "doc", "build", "--yes" })
  self:assert_equal("shop", seen.module)
  local _, _, _, other = run({ "doc", "build", "--yes" }, { manifest = 'return { name = "my-api" }' })
  self:assert_equal("my_api", other.module)
end

--- The program of the real `generate`: it runs in a child interpreter whose module path is the project's, here completed with
--- the sources of this checkout (`hecate.json`, `hecate.reactor`); `hecate.doc` is a stand-in that records the options it got.
function T:test_the_program_builds_the_application_of_the_project_and_reports_as_json()
  local reactor = require("hecate.reactor")
  local json = require("hecate.json")
  local project_process = require("hecate.cli.internal.project_process")
  local base = os.tmpname()
  os.remove(base)
  local project = base .. "-doc"
  local here_directory = require("hecate.cli.main").current_directory() or "."
  local windows = package.config:sub(1, 1) == "\\"
  local function shell(command) return os.execute(command) end
  shell((windows and "mkdir " or "mkdir -p ") .. '"' .. project .. (windows and "\\src\\hecate" or "/src/hecate") .. '"')
  local separator = windows and "\\" or "/"
  local function write(relative, text)
    local handle = assert(io.open(project .. separator .. relative:gsub("/", separator), "wb"))
    handle:write(text)
    handle:close()
  end
  write("src/hecate/doc.lua", [=[return { generate_project_documentation = function(options)
    local application = options.application
    return { files = 1, bytes = 2, problems = {}, sites = {},
      echoed = { project_dir = options.project_dir, has_application = application ~= nil and application.marker or false } }
  end }]=])
  write("src/shop.lua", [=[return { application = function(options) return { marker = "built" } end }]=])
  local ok, failure = pcall(function()
    local context = { runtime = { hecate_version = "0.1.0", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = project, lua_interpreter = "lua" } }
    local process = {
      run_process = function(program, args, options)
        -- The child starts in the project: the relative entries of this process are made absolute.
        local function absolute(list)
          local entries = {}
          for entry in list:gmatch("[^;]+") do
            entries[#entries + 1] = (entry:match("^/") or entry:match("^%a:[/\\]")) and entry or (here_directory .. "/" .. entry:gsub("^%./", ""))
          end
          return table.concat(entries, ";")
        end
        options.env.LUA_PATH = options.env.LUA_PATH .. ";" .. absolute(package.path)
        options.env.LUA_PATH_5_5 = options.env.LUA_PATH
        options.env.LUA_CPATH = (options.env.LUA_CPATH or "") .. ";" .. absolute(package.cpath)
        options.env.LUA_CPATH_5_5 = options.env.LUA_CPATH
        return reactor.run_process(program, args, options)
      end,
      interpreter = "lua",
    }
    local result = project_process.run(context, process, doc_command.PROGRAM, { HECATE_CLI_OPTIONS = json.encode({ project_dir = project }), HECATE_CLI_MODULE = "shop" }, "the build of the documentation")
    local report = json.decode(result.stdout)
    self:assert_equal(1, report.files)
    self:assert_equal(project, report.echoed.project_dir)
    self:assert_equal("built", report.echoed.has_application, "the application of the project reached the generator")
    -- A module that does not exist leaves the reference out, silently: the build goes on without an application.
    local plain = project_process.run(context, process, doc_command.PROGRAM, { HECATE_CLI_OPTIONS = json.encode({ project_dir = project }), HECATE_CLI_MODULE = "absent_module" }, "the build")
    self:assert_equal(false, json.decode(plain.stdout).echoed.has_application)
  end)
  shell((windows and "rmdir /s /q " or "rm -rf ") .. '"' .. project .. '"')
  if not ok then error(failure, 0) end
end

return require("hecate.core").finalise(T)
