-- The `http` section of the configuration and the server options it makes.
local harness_ok, harness = pcall(require, "harness.test")
local test = harness_ok and harness or require("hecate.test")
local config = require("hecate.config")
local serving = require("bookshelf.serving")

local T = test.Case("ServingTest")

--- The configuration of the application with some variables of the
--- environment; the files of `config/` are not read.
local function load(variables, files)
  return config.load({
    properties = serving.properties,
    getenv = function(name) return variables[name] end,
    read_file = function(path)
      if files and files[path] then return files[path] end
      return nil, "no such file", true
    end,
  })
end

function T:test_the_defaults_are_the_values_of_development()
  local options = serving.server_options(load({}))
  self:assert_equal("127.0.0.1", options.host)
  self:assert_equal(8080, options.port)
  self:assert_equal(65536, options.max_content)
  self:assert_equal(nil, options.max_connections)
  self:assert_equal(nil, options.tls)
end

function T:test_a_variable_of_the_environment_sets_a_key()
  local options = serving.server_options(load({
    HECATE_HTTP__HOST = "0.0.0.0",
    HECATE_HTTP__PORT = "9000",
    HECATE_HTTP__MAX_CONNECTIONS = "500",
  }))
  self:assert_equal("0.0.0.0", options.host)
  self:assert_equal(9000, options.port)
  self:assert_equal(500, options.max_connections)
end

function T:test_a_value_out_of_range_stops_the_boot()
  local ok = pcall(load, { HECATE_HTTP__PORT = "70000" })
  self:assert_false(ok)
end

function T:test_a_missing_certificate_file_is_named()
  local configuration = load({
    HECATE_HTTP__TLS__CERTIFICATE_FILE = "/nonexistent/server.pem",
    HECATE_HTTP__TLS__KEY_FILE = "/nonexistent/server.key",
  })
  local ok, failure = pcall(serving.server_options, configuration)
  self:assert_false(ok)
  self:assert_true(tostring(failure):find("/nonexistent/server.pem", 1, true) ~= nil)
end

return T
