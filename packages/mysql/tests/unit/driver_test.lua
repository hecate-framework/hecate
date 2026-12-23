-- The driver: URLs, options, the descriptor, and the conformance suite of `hecate.sql` on a scripted server.
---@diagnostic disable: undefined-field  -- the errors of `pcall` are classes with `code` and `context`
local test = require("hecate.test")
local core = require("hecate.core")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")
local crypto = require("hecate.mysql.crypto")
local support = require("hecate.mysql.testing")
local T = test.Case("MysqlDriverTest")

function T:set_up() support.fake_sha256() end
function T:tear_down() crypto.set_provider(nil) end

local function scripted_driver(seen)
  return mysql.Driver({ dial = function(host, port)
    if seen then seen.host, seen.port = host, port end
    return support.session(function(command)
      if command:byte(1) == 0x16 then return support.prepare_ok(1, 0) end
      if command:byte(1) == 0x19 then return nil end
      return support.ok()
    end)
  end })
end

function T:test_a_url_gives_host_port_and_credentials()
  local seen = {}
  local connection = scripted_driver(seen):connect("mysql://bob@db.example:3307/app")
  self:assert_equal("db.example", seen.host)
  self:assert_equal(3307, seen.port)
  self:assert_equal("8.0.36", connection:server_version())
  connection:close()
  scripted_driver(seen):connect({ user = "bob", host = "other" }):close()
  self:assert_equal(3306, seen.port)
end

function T:test_a_url_of_another_scheme_or_without_user_is_refused()
  local driver = scripted_driver()
  self:assert_false(pcall(driver.connect, driver, "postgresql://bob@db/app"))
  local ok, err = pcall(driver.connect, driver, "mysql://db/app")
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, core.ArgumentError))
  self:assert_false(pcall(driver.connect, driver, "mysql://bob@db/app?tls=sometimes"))
end

function T:test_the_driver_reports_a_descriptor_and_the_module_connects()
  local d = mysql.Driver():descriptor()
  self:assert_equal("mysql", d.dialect)
  self:assert_equal("function", type(mysql.connect))
end

sql.conformance.add(T, {
  make_driver = function() return scripted_driver() end,
  target = "mysql://bob@db.example/app",
})

return T
