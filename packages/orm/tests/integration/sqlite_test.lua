-- The ORM against SQLite (ADR 0011). `HECATE_SQLITE_URL` names the database; see tests/support/database_suite.lua.
local test = require("hecate.test")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local suite = dofile(here:match("^(.*)/[^/]+$") .. "/../support/database_suite.lua")

local T = test.Case("OrmSqliteTest")

suite.add(T, { database = "sqlite", driver = "hecate.sqlite", url_variable = "HECATE_SQLITE_URL",
  require_variable = "HECATE_REQUIRE_SQLITE" })

return T
