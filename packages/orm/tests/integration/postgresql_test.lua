-- The ORM against PostgreSQL (ADR 0011). `HECATE_POSTGRESQL_URL` names the database; see tests/support/database_suite.lua.
local test = require("hecate.test")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local suite = dofile(here:match("^(.*)/[^/]+$") .. "/../support/database_suite.lua")

local T = test.Case("OrmPostgresqlTest")

suite.add(T, { database = "postgresql", driver = "hecate.postgresql", url_variable = "HECATE_POSTGRESQL_URL",
  require_variable = "HECATE_REQUIRE_POSTGRESQL" })

return T
