---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields
-- The scripts of `tour/` print what the pages of the guide show, in
-- `-- Prints:` blocks under the lines that print. This file runs them and
-- compares.
-- Repository only: it needs the tools of the repository (`tools/`), so
-- `hecate test` of the project skips it.
local test = require("hecate" .. ".test")
-- the tools of the repository are on the path of its tests only
if not pcall(require, "lib.util") then return test.Case("TourTest (repository only)") end
local examples = require("hecate" .. ".test.examples")
local T = test.Case("BookshelfTourTest")
-- these tests run reactors themselves: no reactor around them
T.synchronous = true

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/[^/]+$") .. "/tour"

function T:test_every_script_prints_what_its_blocks_say()
  examples.check(self, directory, { "violations", "filter", "contract", "not_found", "domain_errors", "unexpected" })
end

return require("hecate.core").finalise(T)
