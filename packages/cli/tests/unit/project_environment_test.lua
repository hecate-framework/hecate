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

return require("hecate.core").finalise(T)
