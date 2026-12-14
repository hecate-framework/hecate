local test = require("hecate.test")
local core = require("hecate.core")
local project_environment = require("hecate.cli.internal.project_environment")
local T = test.Case("CliProjectEnvironmentTest")

function T:test_a_percent_sign_in_the_project_path_is_refused_on_windows()
  local err = self:assert_error(function()
    project_environment.check_project_path({ platform = "windows-x86_64", project_dir = "C:/work/%PATH%/shop" })
  end)
  self:assert_true(core.is_instance_of(err, core.ConfigurationError), tostring(err))
  self:assert_true(tostring((err --[[@as hecate.core.Error]]).message):find("'%'", 1, true) ~= nil)
end

function T:test_a_percent_sign_is_ordinary_elsewhere_and_a_clean_windows_path_passes()
  project_environment.check_project_path({ platform = "linux-x86_64", project_dir = "/work/100%/shop" })
  project_environment.check_project_path({ platform = "macos-arm64", project_dir = "/work/100%/shop" })
  project_environment.check_project_path({ platform = "windows-x86_64", project_dir = "C:/work/shop" })
end

function T:test_the_directories_of_a_path_are_listed_outermost_first()
  self:assert_equal("a,a/b", table.concat(project_environment.directories_of("a/b/file"), ","))
  self:assert_equal("/home,/home/x", table.concat(project_environment.directories_of("/home/x/file"), ","))
  self:assert_equal("C:/Users,C:/Users/x", table.concat(project_environment.directories_of("C:/Users/x/file"), ","))
  self:assert_equal(0, #project_environment.directories_of("file"))
  self:assert_equal(0, #project_environment.directories_of("/file"))
end

function T:test_the_real_environment_writes_and_reads_below_the_project()
  local base = os.tmpname()
  os.remove(base)
  base = base:gsub("\\", "/")
  local environment = project_environment.real({ platform = "linux-x86_64", lua_version = "5.5.1", hecate_version = "0", project_dir = base .. "/" })
  self:assert_equal(base .. "/.hecate/luarocks", environment.work_dir)
  self:assert_equal(base .. "/lua_modules", environment.tree)
  local path = base .. "/.hecate/deep/er/file.txt"
  environment.fs.write(path, "hello")
  local read_back, missing = environment.fs.read(path), environment.fs.read(base .. "/absent.txt")
  self:assert_equal("hello", read_back)
  self:assert_nil(missing)
  os.remove(path)
end

return require("hecate.core").finalise(T)
