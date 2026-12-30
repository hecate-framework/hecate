-- The examples included in the guide are tested files (`hecate.test.examples`): they run in memory, so they need the
-- native module only. Without it the test is skipped visibly, and fails when `HECATE_REQUIRE_SQLITE_MODULE=1`.
local test = require("hecate.test")
local core = require("hecate.core")
local examples = require("hecate.test.examples")
local T = test.Case("SqliteExamplesTest")
T.synchronous = true -- the examples run a reactor themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"

function T:test_the_examples_run_and_print_what_they_say()
  if not pcall(core.require_native, "hecate.sqlite.native") then
    if os.getenv("HECATE_REQUIRE_SQLITE_MODULE") == "1" then self:fail("hecate.sqlite.native cannot be loaded") end
    print("SKIP the sqlite examples: hecate.sqlite.native is not built")
    return
  end
  examples.check(self, directory, { "hecate.sqlite.connect", "hecate.sqlite.Connection.transaction" })
end

return require("hecate.core").finalise(T)
