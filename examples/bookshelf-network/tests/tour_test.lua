---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields
-- The scripts of `tour/` print what the pages of "Down to the network" show,
-- in `-- Prints:` blocks under the lines that print. This file runs them and
-- compares. Loopback networking only. The TLS tour needs the native module
-- (`lua tools/run.lua build-native net`); without it the test says so and
-- skips it, unless HECATE_REQUIRE_TLS=1.
-- Repository only: it needs the tools of the repository (`tools/`).
local test = require("hecate" .. ".test")
-- the tools of the repository are on the module path of its tests, and only there
if not pcall(require, "lib.util") then return test.Case("NetworkTourTest (repository only)") end
local examples = require("hecate" .. ".test.examples")
local T = test.Case("BookshelfNetworkTourTest")
T.synchronous = true -- its tests run reactors themselves, which cannot nest in the reactor of a test

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/[^/]+$") .. "/tour"

function T:test_every_script_prints_what_its_blocks_say()
  local names = {
    "lookup", "connect_refused", "stream_framing", "backpressure", "half_close", "cancel_read",
    "resolve", "datagrams", "local_socket",
    "fields", "wire_exchange", "wire_chunked", "wire_refusals",
    "names_spellings", "names_normalise", "names_forms",
    "classes_basic", "classes_finalise", "classes_errors",
  }
  if require("hecate.net").tls.available() or os.getenv("HECATE_REQUIRE_TLS") == "1" then
    names[#names + 1] = "tls_lookup"
    names[#names + 1] = "tls_refusals"
  else
    print("SKIP tls: the native TLS module is not built")
  end
  examples.check(self, directory, names)
end

return require("hecate.core").finalise(T)
