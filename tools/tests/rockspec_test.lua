local test = require("hecate.test")
local rockspec = require("lib.rockspec")
local T = test.Case("RockspecTest")

local GENERATED = 'package = "hecate-x"\n\ndependencies = {\n  "lua >= 5.5, < 5.6",\n}\n\nbuild = {\n  type = "builtin",\n  modules = {},\n}\n'
local CUSTOM = 'build = {\n  type = "builtin",\n  modules = { ["hecate.x"] = "src/hecate/x/init.lua" },\n  install = { lib = { ["hecate.x.native"] = "native.so" } },\n}\n'

local SOURCE = 'rockspec_format = "3.0"\npackage = "hecate-net"\nversion = "scm-1"\n\nsource = {\n  url = "git+https://github.com/hecate-framework/hecate-net.git",\n}\n\ndescription = {\n  license = "MIT",\n}\n'

function T:test_the_rockspec_of_a_release_names_its_version_and_the_tag_of_its_source()
  local text = assert(rockspec.release_text(SOURCE, "0.1.0-0", "0.1.0-0"))
  self:assert_true(text:find('\nversion = "0.1.0-0"\n', 1, true) ~= nil)
  self:assert_true(text:find('url = "git+https://github.com/hecate-framework/hecate-net.git",\n  tag = "0.1.0-0",\n}', 1, true) ~= nil, text)
  self:assert_equal(nil, rockspec.release_text('package = "x"\nversion = "0.1.0-1"\n', "0.2.0-0", "0.2.0-0"), "only an scm rockspec")
  self:assert_equal(nil, rockspec.release_text(SOURCE:gsub("url = [^\n]*\n", ""), "0.1.0-0", "0.1.0-0"), "a source without url")
end

function T:test_the_rockspec_of_a_release_can_prefix_the_module_paths_when_the_source_is_the_monorepo()
  local meta = 'package = "hecate"\nversion = "scm-1"\n\nsource = {\n  url = "git+https://github.com/hecate-framework/hecate.git",\n}\n\nbuild = {\n  type = "builtin",\n  modules = {\n    ["hecate"] = "src/hecate/init.lua",\n  },\n}\n'
  local text = assert(rockspec.release_text(meta, "0.1.0-0", "0.1.0-0", "packages/hecate/"))
  self:assert_true(text:find('["hecate"] = "packages/hecate/src/hecate/init.lua"', 1, true) ~= nil, text)
  self:assert_true(text:find('tag = "0.1.0-0"', 1, true) ~= nil)
  local again = assert(rockspec.release_text(text:gsub('\nversion = "0.1.0%-0"', '\nversion = "scm-1"'), "0.1.0-0", "0.1.0-0", "packages/hecate/"))
  self:assert_true(again:find("packages/hecate/packages/hecate/", 1, true) == nil, "a path that has the prefix keeps it once")
end

function T:test_a_summary_must_fit_the_column_of_luarocks_org()
  local function spec(summary) return ('package = "hecate-x"\n\ndescription = {\n  summary = "%s",\n  license = "MIT",\n}\n'):format(summary) end
  self:assert_equal(0, #rockspec.summary_problems("hecate-x", spec(("a"):rep(255))))
  local problems = rockspec.summary_problems("hecate-x", spec(("a"):rep(256)))
  self:assert_equal(1, #problems)
  self:assert_true(problems[1]:find("256", 1, true) ~= nil and problems[1]:find("255", 1, true) ~= nil, problems[1])
  self:assert_equal(0, #rockspec.summary_problems("hecate-x", spec(("é"):rep(255))), "characters, not bytes")
  self:assert_equal(0, #rockspec.summary_problems("hecate-x", 'package = "hecate-x"\n'), "no summary, no problem here")
end

function T:test_the_default_build_is_kept_when_nothing_was_edited()
  self:assert_equal(GENERATED, rockspec.keep_build(GENERATED, GENERATED))
  self:assert_equal(GENERATED, rockspec.keep_build(GENERATED, nil))
end

function T:test_a_hand_made_build_survives_regeneration()
  local merged = rockspec.keep_build(GENERATED, 'package = "old"\n\n' .. CUSTOM)
  self:assert_true(merged:find('install = { lib', 1, true) ~= nil)
  self:assert_true(merged:find('package = "hecate-x"', 1, true) ~= nil, "the rest is regenerated")
  self:assert_nil(merged:find("src/hecate/x/init.lua", 1, true), "modules follow src/, not the old build")
end

function T:test_the_build_block_is_found_with_nested_braces()
  self:assert_equal(CUSTOM:match("(%b{})"), rockspec.build_block("x\n" .. CUSTOM))
end

function T:test_the_dependencies_of_a_readme_cell_carry_an_optional_minimum()
  local deps = rockspec.readme_dependencies("[`core`](../core), [`unicode-data`](../unicode-data) (>= 18.0.0), [`json`](../json)")
  self:assert_equal(3, #deps)
  self:assert_equal("core", deps[1].name)
  self:assert_nil(deps[1].minimum)
  self:assert_equal("unicode-data", deps[2].name)
  self:assert_equal("18.0.0", deps[2].minimum)
  self:assert_nil(deps[3].minimum)
  self:assert_equal('"hecate-unicode-data >= 18.0.0"', rockspec.dependency_string(deps[2]))
  self:assert_equal('"hecate-core"', rockspec.dependency_string(deps[1]))
  self:assert_equal(0, #rockspec.readme_dependencies("none"))
end

function T:test_the_licence_follows_the_package()
  self:assert_equal("MIT", rockspec.license("core"))
  self:assert_equal("Unicode-3.0", rockspec.license("unicode-data"))
end

function T:test_a_dependency_is_constrained_by_a_lower_bound_only()
  local function spec(dep) return ('\ndependencies = {\n  "lua >= 5.5, < 5.6",\n  "%s",\n}\n'):format(dep) end
  self:assert_equal(0, #rockspec.constraint_problems("r", spec("hecate-unicode-data >= 18.0.0")))
  self:assert_equal(0, #rockspec.constraint_problems("r", spec("hecate-core")))
  for _, bad in ipairs({ "hecate-unicode-data == 18.0.0", "hecate-unicode-data >= 18.0.0, < 19", "hecate-core ~> 1.0", "hecate-core < 2.0.0" }) do
    self:assert_equal(1, #rockspec.constraint_problems("r", spec(bad)), bad)
  end
end

function T:test_the_data_rock_is_versioned_by_the_unicode_version()
  self:assert_nil(rockspec.version_problem("unicode-data", "scm-1", "0.1.0", "18.0.0"))
  self:assert_nil(rockspec.version_problem("unicode-data", "18.0.0-1", "0.1.0", "18.0.0"))
  self:assert_nil(rockspec.version_problem("unicode-data", "18.0.0-2", "0.1.0", "18.0.0"))
  self:assert_not_nil(rockspec.version_problem("unicode-data", "0.1.0-1", "0.1.0", "18.0.0"))
  self:assert_nil(rockspec.version_problem("core", "0.1.0-1", "0.1.0", "18.0.0"))
  self:assert_not_nil(rockspec.version_problem("core", "18.0.0-1", "0.1.0", "18.0.0"))
end

function T:test_reads_the_version_field_of_a_top_level_module()
  self:assert_equal("0.0.0", rockspec.module_version('local core = {\n  version = "0.0.0",\n  Error = 1,\n}\nreturn core\n'))
  self:assert_equal("1.2.3", rockspec.module_version('local M = {}\nM.version = "1.2.3"\nreturn M\n'))
  self:assert_nil(rockspec.module_version('local M = {}\nreturn M\n'))
  self:assert_nil(rockspec.module_version('local M = {\n  unicode_version = "18.0.0",\n}\n'))
end

function T:test_only_the_data_rock_has_no_version_field()
  self:assert_true(rockspec.version_field_exempt["unicode-data"])
  self:assert_nil(rockspec.version_field_exempt.unicode)
  self:assert_nil(rockspec.version_field_exempt.core)
end

function T:test_check_versions_compares_the_version_field_with_version_file()
  local task = require("tasks.check_versions")
  local root = os.tmpname()
  os.remove(root)
  local function write(path, text)
    local f = assert(io.open(root .. "/" .. path, "wb"))
    f:write(text)
    f:close()
  end
  for _, dir in ipairs({ "packages", "packages/core", "packages/core/src", "packages/core/src/hecate", "packages/core/src/hecate/core" }) do
    require("lib.util").mkdir(root .. "/" .. dir)
  end
  write("VERSION", "1.0.0\n")
  write("packages/core/src/hecate/core/init.lua", 'local core = {\n  version = "1.0.0",\n}\nreturn core\n')
  self:assert_true(task.run({ root = root }).ok)
  write("packages/core/src/hecate/core/init.lua", 'local core = {\n  version = "0.0.0",\n}\nreturn core\n')
  local report = task.run({ root = root })
  self:assert_false(report.ok)
  self:assert_true(report.problems[1]:find("version field is 0.0.0, VERSION is 1.0.0", 1, true) ~= nil)
  write("packages/core/src/hecate/core/init.lua", "return {}\n")
  self:assert_false(task.run({ root = root }).ok)
  require("lib.util").remove_tree(root)
end

local BUILD = 'package = "hecate-x"\n\nbuild = {\n  type = "builtin",\n  modules = {\n    ["hecate.x"] = "src/hecate/x/init.lua",\n  },\n}\n'

function T:test_a_binary_rock_installs_the_built_modules_and_the_licence_page()
  local text = rockspec.binary_text(BUILD, { ["hecate.x.native"] = "native/hecate_x.so" }, "licences")
  self:assert_not_nil(text)
  local build = rockspec.build_block(text or "") or ""
  self:assert_true(build:find('install = { lib = { ["hecate.x.native"] = "native/hecate_x.so" } }', 1, true) ~= nil)
  self:assert_true(build:find('copy_directories = { "licences" }', 1, true) ~= nil)
  self:assert_true(build:find('["hecate.x"] = "src/hecate/x/init.lua"', 1, true) ~= nil, "the Lua modules stay")
end

function T:test_a_binary_rock_refuses_a_rockspec_that_already_installs()
  local custom = BUILD:gsub("\n}\n$", '\n  install = { lib = {} },\n}\n')
  self:assert_nil(rockspec.binary_text(custom, { a = "b.so" }, "licences"))
end

function T:test_the_licence_page_of_a_native_module_is_required()
  self:assert_equal(0, #rockspec.licence_page_problems("net", true, true))
  self:assert_equal(1, #rockspec.licence_page_problems("net", true, false))
  self:assert_equal(0, #rockspec.licence_page_problems("core", false, false))
end

function T:test_the_reactor_declares_luv_as_an_external_dependency()
  self:assert_equal("luv >= 1.53.0, < 1.54", rockspec.external_dependencies("reactor")[1])
  self:assert_equal(0, #rockspec.external_dependencies("core"))
end

function T:test_missing_external_names_a_dependency_the_rockspec_lacks()
  local without = 'dependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-core",\n}\n'
  local with = 'dependencies = {\n  "lua >= 5.5, < 5.6",\n  "hecate-core",\n  "luv >= 1.53.0, < 1.54",\n}\n'
  self:assert_equal("luv >= 1.53.0, < 1.54", rockspec.missing_external("reactor", "\n" .. without)[1])
  self:assert_equal(0, #rockspec.missing_external("reactor", "\n" .. with))
  self:assert_equal(0, #rockspec.missing_external("core", "\n" .. without))
end

return require("hecate.core").finalise(T)
