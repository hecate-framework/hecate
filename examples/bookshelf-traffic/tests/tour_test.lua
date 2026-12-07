---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields
-- The scripts of `tour/` print what the pages of the guide show, in
-- `-- Prints:` blocks under the lines that print. This file runs them and
-- compares.
-- Repository only: it needs the tools of the repository (`tools/`), so
-- `hecate test` of the project skips it.
local test = require("hecate" .. ".test")
-- the tools of the repository are on the module path of its tests, and only there
if not pcall(require, "lib.util") then return test.Case("TourTest (repository only)") end
local examples = require("hecate" .. ".test.examples")
local T = test.Case("TrafficTourTest")
T.synchronous = true -- its tests run reactors themselves, which cannot nest in the reactor of a test

local TOURS = {
  "routes", "serve", "filters", "json", "forms", "streaming", "client", "container",
}
-- The documentation tour builds a site: it needs the native module of
-- `hecate.doc` (`lua tools/run.lua build-native doc`).
if pcall(require, "hecate.doc.native") then
  TOURS[#TOURS + 1] = "documentation"
else
  print("SKIP documentation: the native module of hecate.doc is not built")
end

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/[^/]+$") .. "/tour"

function T:test_every_script_prints_what_its_blocks_say()
  examples.check(self, directory, TOURS)
end

return require("hecate.core").finalise(T)
