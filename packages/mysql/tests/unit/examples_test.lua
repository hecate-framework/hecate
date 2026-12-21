-- The examples included in the guide are tested files (`hecate.test.examples`). They need a server
-- (`HECATE_MYSQL_URL`, a service container in CI) and are skipped visibly without it.
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("MysqlExamplesTest")
T.synchronous = true -- the examples run a reactor themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"

function T:test_the_examples_with_a_server_run_and_print_what_they_say()
  if not os.getenv("HECATE_MYSQL_URL") then
    if os.getenv("HECATE_REQUIRE_MYSQL") == "1" then self:fail("set HECATE_MYSQL_URL to run the examples") end
    print("SKIP the mysql examples: HECATE_MYSQL_URL is not set")
    return
  end
  examples.check(self, directory, { "hecate.mysql.connect", "hecate.mysql.Connection.transaction" })
end

return require("hecate.core").finalise(T)
