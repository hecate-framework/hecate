---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields
-- The scripts of `tour/` print what the pages of the guide show, in
-- `-- Prints:` blocks under the lines that print. This file runs them and
-- compares.
-- Repository only: it needs the harness of the repository (`tools/`), so
-- `hecate test` of the project skips it.
local harness_ok, test = pcall(require, "harness.test")
if not harness_ok then return require("hecate.test").Case("TourTest (repository only)") end
local examples = require("harness.examples")
local T = test.Case("ShelfworkTourTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/[^/]+$") .. "/tour"

function T:test_every_script_prints_what_its_blocks_say()
  local tours = {
    "coroutines", "waiting", "scope", "fork_join", "select", "importer", "lending",
    "deadline", "cleanup",
    "offload", "offload_rules",
    "run_process", "checker", "hand_over",
  }
  -- The cancelled write fills the buffers of a socket whose peer never reads:
  -- how much fits depends on the kernel, and a write that fits is not
  -- cancelled. The page shows the behaviour of Linux and macOS.
  if package.config:sub(1, 1) == "\\" then
    print("SKIP cancelled_io: the socket buffers of Windows differ")
  else
    table.insert(tours, 10, "cancelled_io")
  end
  examples.check(self, directory, tours)
end

return T
