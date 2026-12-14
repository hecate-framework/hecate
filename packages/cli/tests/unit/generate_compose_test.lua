local test = require("hecate.test")
local app = require("hecate.cli.app")
local generate_compose = require("hecate.cli.commands.generate_compose")
local compose = require("hecate.cli.templates.compose")
local T = test.Case("CliGenerateComposeTest")
local here = debug.getinfo(1, "S").source:match("^@(.*)[/\\][^/\\]*$") or "."
local nested = dofile(here .. "/../support/nested_guard.lua")

local function run(args, opts)
  opts = opts or {}
  local written = {}
  local dependencies = {
    fs = { read = nested.outside(function(path) return path == opts.existing and opts.existing_text or nil end) },
    write = function(path, text) written[path] = text end,
    exists = function(path) return path == opts.existing end,
    run = nested.run,
  }
  local command = setmetatable({ run = function(context) return generate_compose.execute(context, dependencies) end }, { __index = generate_compose })
  local out, err = {}, {}
  local code = app.run(args, {
    commands = { command },
    runtime = { hecate_version = "0.4.2", lua_version = "5.5.1", platform = "linux-x86_64", project_dir = "/srv/shop" },
    write = function(text) out[#out + 1] = text end,
    write_error = function(text) err[#err + 1] = text end,
  })
  return code, table.concat(out, "\n"), table.concat(err, "\n"), written
end

function T:test_dev_is_the_default_and_names_the_version_of_hecate()
  local code, _, _, written = run({ "generate", "compose" })
  self:assert_equal(0, code)
  local text = written["docker-compose.yml"]
  self:assert_true(text ~= nil)
  self:assert_true(text:find("image: hecateframework/build:0.4.2-lua5.5-debian", 1, true) ~= nil, text)
  self:assert_true(text:find("<version>", 1, true) == nil and text:find("@", 1, true) == nil, text)
  self:assert_true(text:find("swaggerapi/swagger-ui", 1, true) ~= nil)
end

function T:test_prod_is_the_read_only_example()
  local code, _, _, written = run({ "generate", "compose", "prod", "--output=compose.prod.yaml" })
  self:assert_equal(0, code)
  local text = written["compose.prod.yaml"]
  self:assert_true(text:find("read_only: true", 1, true) ~= nil, text)
  self:assert_true(text:find("hecateframework/build", 1, true) == nil)
end

function T:test_an_unknown_kind_and_extra_arguments_are_usage_errors()
  local code, _, err, written = run({ "generate", "compose", "staging" })
  self:assert_equal(2, code)
  self:assert_true(err:find("available: dev, prod", 1, true) ~= nil, err)
  self:assert_equal(2, (run({ "generate", "compose", "dev", "prod" })))
  self:assert_true(next(written) == nil)
end

function T:test_an_existing_file_is_kept_unless_force()
  local code, _, err, written = run({ "generate", "compose" }, { existing = "docker-compose.yml", existing_text = "old\n" })
  self:assert_equal(1, code)
  self:assert_true(err:find("--force", 1, true) ~= nil, err)
  self:assert_true(next(written) == nil)
  local code2, out2, _, written2 = run({ "generate", "compose", "--force" }, { existing = "docker-compose.yml", existing_text = "old\n" })
  self:assert_equal(0, code2)
  self:assert_true(out2:find("-old", 1, true) ~= nil, out2)
  self:assert_true(written2["docker-compose.yml"] ~= nil)
  local same = compose.text("dev", "0.4.2")
  local code3, out3, _, written3 = run({ "generate", "compose", "--force" }, { existing = "docker-compose.yml", existing_text = same })
  self:assert_equal(0, code3)
  self:assert_true(out3:find("unchanged", 1, true) ~= nil, out3)
  self:assert_true(next(written3) == nil)
end

--- The files of `docker/compose/` are the documentation's examples: the templates must not drift from them. Only
--- checked from a checkout of the monorepo (the mirror of the package does not have the directory). In a checkout of
--- the monorepo (`docker/README.md` is there) a missing file is a failure, not a skipped check: a guard that passes when
--- the file is gone guards nothing.
function T:test_the_templates_equal_the_examples_of_the_documentation()
  local monorepo = io.open(here .. "/../../../../docker/README.md", "rb")
  if monorepo then monorepo:close() end
  for kind, name in pairs({ dev = "compose.dev.yaml", prod = "compose.prod.yaml" }) do
    local handle = io.open(here .. "/../../../../docker/compose/" .. name, "rb")
    if monorepo and not handle then self:fail("docker/compose/" .. name .. " is missing from the monorepo: the drift guard has nothing to compare") end
    if handle then
      local text = handle:read("a")
      handle:close()
      text = text:gsub("; replace <version> with a published Hecate version %(for example 0%.1%.0%)%.",
        ": the tag of the build image is the Hecate version that generated this file.")
      self:assert_equal(text:gsub("<version>", "0.4.2"), compose.text(kind, "0.4.2"))
    end
  end
end

return require("hecate.core").finalise(T)
