---@diagnostic disable: undefined-field
-- The real native module, without a server: it loads, wakes the reactor and reports a server that cannot be reached. This
-- is what runs on every platform of CI; `server_test.lua` needs a server. Without the module the test is skipped visibly,
-- and fails when `HECATE_REQUIRE_MYSQL_MODULE=1`.
local test = require("hecate.test")
local core = require("hecate.core")
local net = require("hecate.net")
local sql = require("hecate.sql")
local mysql = require("hecate.mysql")
local T = test.Case("MysqlModuleTest")

function T:test_the_module_loads_and_reports_a_server_that_is_not_there()
  if not pcall(core.require_native, "hecate.mysql.native") then
    if os.getenv("HECATE_REQUIRE_MYSQL_MODULE") == "1" then self:fail("hecate.mysql.native cannot be loaded") end
    print("SKIP: hecate.mysql.native is not built")
    return
  end
  -- a port that was just free: nothing listens on it
  local listener = net.listen("127.0.0.1", 0, { family = "inet" })
  local port = listener:local_address().port
  listener:close()
  local ok, err = pcall(mysql.connect, { user = "nobody", host = "127.0.0.1", port = port, tls = false })
  self:assert_false(ok)
  self:assert_true(core.is_instance_of(err, sql.ConnectionError))
  self:assert_equal("unreachable", err.context.reason)
end

return T
