-- The examples included in the documentation are tested files: each one runs without error, and what a line
-- prints is written in a `-- Prints:` block directly under that line (the shared runner
-- `hecate.test.examples` checks both; `docs/architecture/documentation.md`, "Code examples").
local test = require("hecate.test")
local examples = require("hecate.test.examples")
local T = test.Case("SecurityExamplesTest")
T.synchronous = true -- some examples run a reactor themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/unit/") .. "/examples"
local NAMES = {
  "hecate.security.PasswordHashing", "hecate.security.Sessions", "hecate.security.BearerAuthentication",
  "hecate.security.Authorisation", "hecate.security.BearerAuthentication.security_scheme",
}

function T:test_every_example_runs_and_prints_what_it_says()
  examples.check(self, directory, NAMES)
end

return require("hecate.core").finalise(T)
