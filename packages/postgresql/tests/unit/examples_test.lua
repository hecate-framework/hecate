-- The examples included in the reference pages are tested files (`hecate.test.examples`). The two that need no server
-- always run; the others need `HECATE_POSTGRESQL_URL` (a service container in CI) and are skipped visibly without it.
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("PostgresqlExamplesTest")
T.synchronous = true -- the examples run a reactor themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"

function T:test_the_examples_without_a_server_run_and_print_what_they_say()
  examples.check(self, directory, { "hecate.postgresql.parse_url", "hecate.postgresql.codecs" })
end

function T:test_the_examples_with_a_server_run_and_print_what_they_say()
  if not os.getenv("HECATE_POSTGRESQL_URL") then
    if os.getenv("HECATE_REQUIRE_POSTGRESQL") == "1" then self:fail("set HECATE_POSTGRESQL_URL to run the examples") end
    print("SKIP the postgresql examples that need a server: HECATE_POSTGRESQL_URL is not set")
    return
  end
  examples.check(self, directory, { "hecate.postgresql.connect", "hecate.postgresql.Connection.copy_from",
    "hecate.postgresql.Connection.listen" })
end

return require("hecate.core").finalise(T)
