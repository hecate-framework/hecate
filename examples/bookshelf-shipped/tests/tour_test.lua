---@diagnostic disable: need-check-nil, param-type-mismatch, missing-fields
-- The scripts of `tour/` print what the pages of the guide show, in
-- `-- Prints:` blocks under the lines that print. This file runs them and
-- compares.
-- Repository only: it needs the harness of the repository (`tools/`), so
-- `hecate test` of the project skips it. The scripts open real sockets, and
-- `tls` needs the native TLS module of `hecate.net` (`lua tools/run.lua
-- build-native net`).
local harness_ok, test = pcall(require, "harness.test")
if not harness_ok then return require("hecate.test").Case("TourTest (repository only)") end
local examples = require("harness.examples")
local http = require("hecate.http")
local tls = require("hecate.net").tls
local T = test.Case("BookshelfShippedTourTest")

local here = debug.getinfo(1, "S").source:sub(2):gsub("\\", "/")
local directory = here:match("^(.*)/tests/[^/]+$") .. "/tour"

function T:test_the_limits_script_prints_what_its_blocks_say()
  if not http.available() then return end
  examples.check(self, directory, { "limits" })
end

function T:test_the_cors_script_prints_what_its_blocks_say()
  if not http.available() then return end
  examples.check(self, directory, { "cors" })
end

function T:test_the_tls_script_prints_what_its_blocks_say()
  if not http.available() or not tls.available() then return end
  examples.check(self, directory, { "tls" })
end

return T
