---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields
-- The scripts of `tour/` print what the pages of the guide show, in
-- `-- Prints:` blocks under the lines that print. This file runs them and
-- compares.
-- Repository only: it needs the harness of the repository (`tools/`), so
-- `hecate test` of the project skips it.
local harness_ok, test = pcall(require, "harness.test")
if not harness_ok then return require("hecate.test").Case("TourTest (repository only)") end
local examples = require("harness.examples")
local T = test.Case("BookshelfTourTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/[^/]+$") .. "/tour"

function T:test_every_script_prints_what_its_blocks_say()
  examples.check(self, directory, { "violations", "filter", "contract", "not_found", "domain_errors", "unexpected" })
end

return T
