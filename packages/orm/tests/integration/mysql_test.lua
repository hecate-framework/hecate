-- The ORM against MySQL or MariaDB (ADR 0011). `HECATE_MYSQL_URL` names the database; see tests/support/database_suite.lua.
local test = require("hecate.test")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local suite = dofile(here:match("^(.*)/[^/]+$") .. "/../support/database_suite.lua")

local T = test.Case("OrmMysqlTest")

suite.add(T, { database = "mysql", driver = "hecate.mysql", url_variable = "HECATE_MYSQL_URL",
  require_variable = "HECATE_REQUIRE_MYSQL" })

return T
